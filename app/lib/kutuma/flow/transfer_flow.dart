// Added by Neulinc
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/kutuma/flow/flow_tracker.dart';
import 'package:localsend_app/kutuma/flow/reduced_motion.dart';
import 'package:localsend_app/kutuma/receipts/receipt_text.dart';
import 'package:localsend_isolates/model/session_status.dart';
import 'package:localsend_isolates/util/file_size_helper.dart';

/// The blue of the Kutuma mark.
const kutumaBlue = Color(0xff0066ff);

/// The height the animation needs; shown only if that much is free.
const transferFlowHeight = 140.0;

/// About 30 frames a second: smooth enough for dashes, and half the work of following the display.
const _frame = Duration(milliseconds: 33);

class FlowDevice {
  final String name;
  final IconData icon;
  final bool thisPc;

  const FlowDevice({required this.name, required this.icon, this.thisPc = false});
}

/// Whether anything may move: off with Windows "Animation effects", Flutter's flag or the app's own setting.
class _Motion extends StatefulWidget {
  final bool animate;
  final Widget Function(BuildContext context, bool animate) builder;

  const _Motion({required this.animate, required this.builder});

  @override
  State<_Motion> createState() => _MotionState();
}

class _MotionState extends State<_Motion> with WidgetsBindingObserver {
  bool _windowsOff = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_ask());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The setting is changed in another window.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => unawaited(_ask());

  Future<void> _ask() async {
    final off = await windowsAnimationsOff();
    if (mounted && off != _windowsOff) {
      setState(() => _windowsOff = off);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.animate && !_windowsOff && !MediaQuery.disableAnimationsOf(context));
}

/// The sender and the receiver, joined by a line of dashes that flows while bytes do, with the speed below.
class TransferFlow extends StatefulWidget {
  final FlowDevice sender;
  final FlowDevice receiver;
  final SessionStatus status;

  /// Bytes transferred so far.
  final int bytes;

  /// A file is being checked and none is moving, see [isChecking].
  final bool checking;

  /// The app's own animation setting.
  final bool animate;
  final DateTime Function() now;

  const TransferFlow({
    required this.sender,
    required this.receiver,
    required this.status,
    required this.bytes,
    required this.checking,
    this.animate = true,
    this.now = DateTime.now,
    super.key,
  });

  @override
  State<TransferFlow> createState() => TransferFlowState();
}

class TransferFlowState extends State<TransferFlow> {
  final _tracker = FlowTracker();

  /// Seconds of animation so far; only the painted parts listen.
  @visibleForTesting
  final motion = ValueNotifier<double>(0);

  Timer? _timer;
  Duration? _interval;
  bool _animate = false;
  FlowPhase _phase = FlowPhase.idle;
  String _speed = '';
  DateTime? _speedShown;

  @visibleForTesting
  FlowPhase get phase => _phase;

  @override
  void initState() {
    super.initState();
    _evaluate();
  }

  @override
  void didUpdateWidget(TransferFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _evaluate();
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    motion.dispose();
    super.dispose();
  }

  /// Updates the phase and the speed; returns whether what is written changed.
  bool _evaluate() {
    final now = widget.now();
    _tracker.update(widget.bytes, now);
    final phase = _tracker.phase(status: widget.status, checking: widget.checking, now: now);
    var speed = _speed;
    // Twice a second is as fast as a number can be read.
    if (_speedShown == null || now.difference(_speedShown!) >= const Duration(milliseconds: 500)) {
      final bytesPerSecond = _tracker.speed(now);
      if (bytesPerSecond != null) {
        speed = '${bytesPerSecond.asReadableFileSize}/s';
        _speedShown = now;
      }
    }
    final changed = phase != _phase || speed != _speed;
    _phase = phase;
    _speed = speed;
    return changed;
  }

  /// A timer only while something can change: fast while it moves, slow to notice a stall.
  void _schedule() {
    final animated = _animate && (_phase == FlowPhase.moving || _phase == FlowPhase.verifying);
    final interval = widget.status != SessionStatus.sending
        ? null
        : animated
        ? _frame
        : const Duration(milliseconds: 250);
    if (interval == _interval) {
      return;
    }
    _interval = interval;
    _timer?.cancel();
    _timer = interval == null ? null : Timer.periodic(interval, (_) => _tick(interval));
  }

  void _tick(Duration interval) {
    if (interval == _frame) {
      motion.value += interval.inMicroseconds / Duration.microsecondsPerSecond;
    }
    if (_evaluate()) {
      setState(() {});
    }
    _schedule();
  }

  @override
  Widget build(BuildContext context) {
    return _Motion(
      animate: widget.animate,
      builder: (context, animate) {
        _animate = animate;
        _schedule();
        final f = t.kutuma.flow;
        final colors = KutumaColors.of(Theme.of(context).brightness);
        final active = _phase != FlowPhase.stalled && _phase != FlowPhase.broken;
        final label = switch (_phase) {
          FlowPhase.moving => _speed,
          FlowPhase.stalled => f.stalled,
          FlowPhase.broken => f.broken,
          _ => '',
        };
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Device(widget.sender, colors),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 44,
                        width: double.infinity,
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _LinePainter(
                              phase: _phase,
                              motion: motion,
                              color: !active
                                  ? colors.mutedText.withValues(alpha: 0.6)
                                  : _phase == FlowPhase.moving || _phase == FlowPhase.done
                                  ? kutumaBlue
                                  : kutumaBlue.withValues(alpha: 0.4),
                              background: Theme.of(context).scaffoldBackgroundColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (_phase == FlowPhase.verifying)
                        _Verifying(motion: motion, animate: animate)
                      else
                        Text(label, style: TextStyle(fontSize: 13, color: colors.mutedText)),
                    ],
                  ),
                ),
                _Device(widget.receiver, colors),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Device extends StatelessWidget {
  final FlowDevice device;
  final KutumaColors colors;

  const _Device(this.device, this.colors);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 120,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: 44, child: Icon(device.icon, size: 40, color: colors.text)),
          const SizedBox(height: 4),
          Text(
            visibleText(device.name),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (device.thisPc) Text(t.kutuma.flow.thisPc, style: TextStyle(fontSize: 12, color: colors.mutedText)),
        ],
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  static const _dash = 7.0;
  static const _step = 13.0;

  /// Pixels per second.
  static const _speed = 39.0;

  final FlowPhase phase;
  final ValueNotifier<double> motion;
  final Color color;
  final Color background;

  _LinePainter({required this.phase, required this.motion, required this.color, required this.background}) : super(repaint: motion);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    const start = 8.0;
    final end = size.width - 8;
    final line = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    if (phase == FlowPhase.done) {
      canvas.drawLine(Offset(start, y), Offset(end, y), line);
      final center = Offset(size.width / 2, y);
      canvas.drawCircle(center, 15, Paint()..color = background);
      canvas.drawCircle(center, 12, Paint()..color = color);
      final tick = Path()
        ..moveTo(center.dx - 5, center.dy)
        ..lineTo(center.dx - 1.5, center.dy + 3.5)
        ..lineTo(center.dx + 5.5, center.dy - 3.5);
      canvas.drawPath(
        tick,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round,
      );
      return;
    }

    // Towards the receiver, which is on the right.
    final offset = (motion.value * _speed) % _step;
    for (var x = start - _step + offset; x < end; x += _step) {
      final from = max(x, start);
      final to = min(x + _dash, end);
      if (to > from) {
        canvas.drawLine(Offset(from, y), Offset(to, y), line);
      }
    }
  }

  @override
  bool shouldRepaint(_LinePainter oldDelegate) => oldDelegate.phase != phase || oldDelegate.color != color || oldDelegate.background != background;
}

/// A shield that gently pulses, and what it means.
class _Verifying extends StatelessWidget {
  final ValueNotifier<double> motion;
  final bool animate;

  const _Verifying({required this.motion, required this.animate});

  @override
  Widget build(BuildContext context) {
    final colors = KutumaColors.of(Theme.of(context).brightness);
    const shield = Icon(Icons.shield_outlined, color: kutumaBlue, size: 20);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (animate)
          RepaintBoundary(
            child: ValueListenableBuilder(
              valueListenable: motion,
              // Once every 1.6 seconds, between 55 % and full.
              builder: (context, seconds, child) => Opacity(opacity: 0.775 - 0.225 * cos(seconds * 2 * pi / 1.6), child: child),
              child: shield,
            ),
          )
        else
          shield,
        const SizedBox(width: 6),
        Flexible(
          child: Text(t.kutuma.flow.verifying, style: TextStyle(fontSize: 13, color: colors.mutedText)),
        ),
      ],
    );
  }
}

/// The shield on its own, for where files are read before there is a transfer to draw.
class VerifyingLabel extends StatefulWidget {
  final bool animate;

  const VerifyingLabel({this.animate = true, super.key});

  @override
  State<VerifyingLabel> createState() => _VerifyingLabelState();
}

class _VerifyingLabelState extends State<VerifyingLabel> {
  final _motion = ValueNotifier<double>(0);
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _Motion(
      animate: widget.animate,
      builder: (context, animate) {
        if (animate) {
          _timer ??= Timer.periodic(_frame, (_) => _motion.value += _frame.inMicroseconds / Duration.microsecondsPerSecond);
        } else {
          _timer?.cancel();
          _timer = null;
        }
        return _Verifying(motion: _motion, animate: animate);
      },
    );
  }
}
