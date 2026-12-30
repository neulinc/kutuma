import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:logging/logging.dart';

const _channel = MethodChannel('com.neulinc.neusend/titlebar');
final _logger = Logger('TitleBar');

/// Gives the Windows title bar the colors of the app. Does nothing elsewhere.
/// Windows 10 ignores the colors and keeps its own title bar.
class TitleBarColor extends StatefulWidget {
  final Widget child;

  const TitleBarColor({required this.child});

  @override
  State<TitleBarColor> createState() => _TitleBarColorState();
}

class _TitleBarColorState extends State<TitleBarColor> {
  (Color, Color, Brightness)? _applied;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!checkPlatform(const [TargetPlatform.windows])) {
      return;
    }
    final theme = Theme.of(context);
    final colors = (theme.scaffoldBackgroundColor, theme.colorScheme.onSurface, theme.brightness);
    if (colors != _applied) {
      _applied = colors;
      unawaited(_apply(colors.$1, colors.$2, colors.$3));
    }
  }

  Future<void> _apply(Color background, Color text, Brightness brightness) async {
    try {
      await _channel.invokeMethod('setColors', {
        'background': background.toARGB32(),
        'text': text.toARGB32(),
        'dark': brightness == Brightness.dark,
      });
    } catch (e) {
      _logger.warning('Setting the title bar colors failed', e);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
