// Added by Neulinc
import 'package:flutter/services.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:logging/logging.dart';
import 'package:refena_flutter/refena_flutter.dart';

final _logger = Logger('WindowsAccount');
const _channel = MethodChannel('com.neulinc.kutuma/titlebar');

/// Reading the account name is Windows only for now.
bool get windowsAccountSupported => checkPlatform(const [TargetPlatform.windows]);

/// `DOMAIN\user` or `PC\user` of whoever runs Kutuma, as Windows names it.
Future<String?> _windowsAccountName() async {
  if (!windowsAccountSupported) {
    return null;
  }
  try {
    final name = await _channel.invokeMethod<String>('accountName');
    return name == null || name.isEmpty ? null : name;
  } catch (e) {
    _logger.warning('Could not read the Windows account name', e);
    return null;
  }
}

/// "Include my Windows account name on receipts". Off by default.
final includeAccountProvider = NotifierProvider<IncludeAccountNotifier, bool>((ref) => IncludeAccountNotifier());

class IncludeAccountNotifier extends Notifier<bool> {
  @override
  bool init() => ref.read(persistenceProvider).isIncludeWindowsAccount();

  Future<void> set(bool include) async {
    await ref.read(persistenceProvider).setIncludeWindowsAccount(include);
    state = include;
    // A running server tells senders the account when it accepts.
    final account = await ownReceiptAccount(ref);
    try {
      ref.redux(parentIsolateProvider).dispatch(IsolateHttpServerReceiptAccountAction(account: account));
    } catch (e) {
      _logger.warning('Could not update the server', e);
    }
  }
}

/// The account to put on receipts: `null` unless the user turned the setting on.
Future<String?> ownReceiptAccount(Ref ref) async => ref.read(includeAccountProvider) ? await _windowsAccountName() : null;
