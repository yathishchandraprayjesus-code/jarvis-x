import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import 'jarvis_theme.dart';

/// Lightweight animated voice orb reacting to phase and live mic RMS level.
class VoiceOrb extends StatefulWidget {
  const VoiceOrb({
    super.key,
    required this.phase,
    required this.level,
    required this.onTap,
    this.size = 48,
  });

  final VoicePhase phase;
  final double level;
  final VoidCallback onTap;
  final double size;

  @override
  State<VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<VoiceOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant VoiceOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase != widget.phase) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    if (widget.phase == VoicePhase.idle) {
      _controller.stop();
      _controller.value = 0.0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeColor = switch (widget.phase) {
      VoicePhase.listening => JarvisTheme.accent,
      VoicePhase.thinking => JarvisTheme.thinking,
      VoicePhase.speaking => JarvisTheme.accent,
      VoicePhase.error => JarvisTheme.danger,
      VoicePhase.idle => JarvisTheme.surfaceRaised,
    };

    final iconData = switch (widget.phase) {
      VoicePhase.listening => Icons.stop_rounded,
      VoicePhase.thinking => Icons.more_horiz_rounded,
      VoicePhase.speaking => Icons.graphic_eq_rounded,
      VoicePhase.error => Icons.mic_off_rounded,
      VoicePhase.idle => Icons.mic_rounded,
    };

    final iconColor = widget.phase == VoicePhase.idle
        ? JarvisTheme.textPrimary
        : const Color(0xFF081416);

    return GestureDetector(
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final wave = 0.5 + 0.5 * math.sin(_controller.value * 2 * math.pi);
          final isAnimating = widget.phase != VoicePhase.idle;
          final ringScale = switch (widget.phase) {
            VoicePhase.listening => 1.08 + widget.level.clamp(0.0, 1.0) * 0.24 + wave * 0.08,
            VoicePhase.speaking => 1.06 + wave * 0.14,
            VoicePhase.thinking => 1.04 + wave * 0.08,
            _ => 1.0,
          };

          return SizedBox(
            width: widget.size + 14,
            height: widget.size + 14,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (isAnimating)
                  Transform.scale(
                    scale: ringScale,
                    child: Container(
                      width: widget.size,
                      height: widget.size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: activeColor.withValues(alpha: 0.22),
                      ),
                    ),
                  ),
                Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: activeColor,
                    border: widget.phase == VoicePhase.idle
                        ? Border.all(color: JarvisTheme.border, width: 1.2)
                        : null,
                  ),
                  child: Icon(iconData, color: iconColor, size: 22),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
