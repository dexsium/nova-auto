import 'dart:async';
import 'common.dart';
import 'package:flutter/services.dart';

class HoldButton extends StatefulWidget {
  final IconData icon;
  final Color? color;
  final String name;
  final VoidCallback? action;
  final bool large, busy;
  const HoldButton(
    this.icon,
    this.name,
    this.action, {
    this.color,
    this.large = false,
    this.busy = false,
    super.key,
  });
  @override
  State<HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<HoldButton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const holdDuration = Duration(seconds: 2);
  Timer? holdTimer;
  bool get enabled => widget.action != null && !widget.busy;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) cancel();
  }

  late final progress = AnimationController(
    vsync: this,
    duration: holdDuration,
    animationBehavior: AnimationBehavior.preserve,
  );
  int? pointer;
  void cancel() {
    holdTimer?.cancel();
    pointer = null;
    progress.reset();
  }

  @override
  void didUpdateWidget(HoldButton old) {
    super.didUpdateWidget(old);
    if (!enabled || old.name != widget.name) cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    holdTimer?.cancel();
    progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Colors.white;
    final size = widget.large ? 104.0 : 71.0;
    return Semantics(
      label: widget.name,
      button: true,
      enabled: enabled,
      hint: enabled ? 'Удерживайте 2 секунды' : null,
      child: Listener(
        onPointerDown: (e) {
          if (pointer != null || !enabled) {
            return;
          }
          pointer = e.pointer;
          HapticFeedback.selectionClick();
          progress.forward(from: 0);
          holdTimer = Timer(holdDuration, () {
            if (mounted && enabled && pointer == e.pointer) {
              HapticFeedback.mediumImpact();
              widget.action?.call();
            }
          });
        },
        onPointerUp: (e) {
          if (e.pointer == pointer) cancel();
        },
        onPointerCancel: (e) {
          if (e.pointer == pointer) cancel();
        },
        onPointerMove: (e) {
          if (e.pointer == pointer &&
              (e.localPosition - Offset(size / 2, size / 2)).distance >
                  size / 2) {
            cancel();
          }
        },
        child: AnimatedBuilder(
          animation: progress,
          builder: (_, child) => Transform.scale(
            scale: 1 - .055 * progress.value,
            child: Stack(
              children: [
                child!,
                if (progress.value > 0 || widget.busy)
                  Positioned.fill(
                    child: CircularProgressIndicator(
                      value: widget.busy ? null : progress.value,
                      color: Colors.white,
                      strokeWidth: 3,
                    ),
                  ),
              ],
            ),
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    color.withValues(alpha: .15),
                    const Color(0xff111c25),
                  ),
                  widget.color == red
                      ? const Color(0xff260e16)
                      : const Color(0xff101820),
                  const Color(0xff070b10),
                ],
              ),
              border: Border.all(
                color: widget.color ?? Colors.white24,
                width: widget.large ? 2.5 : 1.4,
              ),
              boxShadow: widget.color == null
                  ? []
                  : [
                      BoxShadow(
                        color: color.withValues(alpha: .32),
                        blurRadius: 19,
                      ),
                    ],
            ),
            child: Icon(
              widget.icon,
              color: color,
              size: widget.large ? 44 : 31,
            ),
          ),
        ),
      ),
    );
  }
}

class Countdown extends StatelessWidget {
  final VehicleState v;
  const Countdown(this.v, {super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
    stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
    builder: (_, snapshot) {
      final n = v.remaining(DateTime.now());
      return label(
        'До остановки  ${(n ~/ 60).toString().padLeft(2, '0')}:${(n % 60).toString().padLeft(2, '0')}',
        13,
      );
    },
  );
}
