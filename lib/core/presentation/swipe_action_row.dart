import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

/// Configuration for one directional swipe action in [SwipeActionRow].
class SwipeActionConfig {
  /// Icon rendered inside the revealed action pocket.
  final IconData icon;

  /// Short label (e.g. 'Delete' or 'Edit') revealed as drag nears threshold.
  final String label;

  /// Semantic fill color when armed (e.g. `colorScheme.error` or `colorScheme.primary`).
  final Color color;

  /// Optional explicit icon/text color when armed. When omitted, contrast is
  /// derived automatically from [color]'s brightness so light and dark themes
  /// (including high-luminance primary colors) always remain legible.
  final Color? foregroundColor;

  /// Called after the action is confirmed (and collapse animation finishes if
  /// [dismissOnConfirm] is true, or after snap-back settles when false).
  final VoidCallback onTriggered;

  /// Optional asynchronous confirmation callback (e.g. delete confirmation dialog).
  /// Return `true` to proceed or `false`/`null` to spring the row back cleanly.
  final Future<bool?> Function()? confirmAction;

  /// When `true` and the action proceeds, slides the row out and smoothly
  /// collapses its height before invoking [onTriggered].
  /// When `false` (default, suitable for Edit), springs back to rest cleanly.
  final bool dismissOnConfirm;

  /// Whether crossing the arm threshold or triggering fires subtle haptics.
  final bool enableHaptics;

  const SwipeActionConfig({
    required this.icon,
    required this.label,
    required this.color,
    this.foregroundColor,
    required this.onTriggered,
    this.confirmAction,
    this.dismissOnConfirm = false,
    this.enableHaptics = true,
  });
}

/// An overlap-free, spring-animated horizontal swipe row for `ListView` items.
///
/// Guarantees visual isolation between the sliding foreground and revealed
/// action pocket by:
/// 1. Clipping the entire slot to [borderRadius].
/// 2. Painting an opaque foreground surface (either wrapping [child] in a
///    matching `Material` or using [child]'s own opaque `Card` surface).
/// 3. Confining the action icon/label to a strictly disjoint `[0 .. |dx|]`
///    clipped region with progressive tint/scale/label reveal, threshold haptics,
///    and rubber-band resistance beyond the action threshold.
class SwipeActionRow extends StatefulWidget {
  final Widget child;
  final SwipeActionConfig? startAction;
  final SwipeActionConfig? endAction;

  /// Outer clip radius for both the revealed pocket and the row slot.
  final BorderRadius borderRadius;

  /// Background surface color for the opaque foreground wrapper when
  /// [wrapForegroundInSurface] is `true`. Defaults to `theme.cardTheme.color`
  /// or `theme.colorScheme.surface`.
  final Color? surfaceColor;

  /// Whether to wrap [child] in an opaque `Material(color: surfaceColor)`.
  /// Set to `false` when [child] is already an opaque `Card`.
  final bool wrapForegroundInSurface;

  /// Optional radius applied to the opaque foreground `Material` when
  /// [wrapForegroundInSurface] is `true`.
  final BorderRadius foregroundBorderRadius;

  const SwipeActionRow({
    super.key,
    required this.child,
    this.startAction,
    this.endAction,
    this.borderRadius = BorderRadius.zero,
    this.surfaceColor,
    this.wrapForegroundInSurface = true,
    this.foregroundBorderRadius = BorderRadius.zero,
  });

  @override
  State<SwipeActionRow> createState() => _SwipeActionRowState();
}

class _SwipeActionRowState extends State<SwipeActionRow>
    with TickerProviderStateMixin {
  static const double _flickVelocityThreshold = 650.0;
  static const SpringDescription _settleSpring = SpringDescription(
    mass: 1.0,
    stiffness: 520.0,
    damping: 45.6, // Critically damped (~1.0) so snap-back never overshoots.
  );

  late final AnimationController _offsetController;
  late final AnimationController _collapseController;
  late final AnimationController _pulseController;
  late final Animation<double> _pulseScale;

  double _rawDragOffset = 0.0;
  double _lastWidth = 360.0;
  bool _isDragging = false;
  bool _isBusy = false;
  bool _isDismissed = false;
  bool _thresholdArmed = false;

  /// Locks the visual pocket side during snap-back so tiny numerical tails
  /// can never flash the opposite action.
  int _activeSign = 0; // 1 = startAction, -1 = endAction, 0 = none

  bool get _canSwipe =>
      !_isBusy &&
      !_isDismissed &&
      (widget.startAction != null || widget.endAction != null);

  @override
  void initState() {
    super.initState();
    _offsetController = AnimationController.unbounded(vsync: this, value: 0.0);
    _collapseController = AnimationController(
      vsync: this,
      value: 1.0,
      duration: const Duration(milliseconds: 220),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 190),
    );
    _pulseScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.18)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 45,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.18, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 55,
      ),
    ]).animate(_pulseController);
  }

  @override
  void didUpdateWidget(covariant SwipeActionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.key != oldWidget.key) {
      _offsetController.stop();
      _offsetController.value = 0.0;
      _collapseController.value = 1.0;
      _pulseController.value = 0.0;
      _rawDragOffset = 0.0;
      _isDragging = false;
      _isBusy = false;
      _isDismissed = false;
      _thresholdArmed = false;
      _activeSign = 0;
    }
  }

  @override
  void dispose() {
    _offsetController.dispose();
    _collapseController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  double _triggerThresholdFor(double width) => (width * 0.24).clamp(64.0, 88.0);

  double _maxExtentFor(double width) => (width * 0.38).clamp(100.0, 140.0);

  double _mapRawToVisual(double raw, double threshold, double maxExtent) {
    var clampedRaw = raw;
    if (clampedRaw > 0 && widget.startAction == null) clampedRaw = 0.0;
    if (clampedRaw < 0 && widget.endAction == null) clampedRaw = 0.0;
    if (clampedRaw == 0.0) return 0.0;

    final absRaw = clampedRaw.abs();
    if (absRaw <= threshold) {
      return clampedRaw;
    }

    final headroom = math.max(1.0, maxExtent - threshold);
    final excess = absRaw - threshold;
    final damped = headroom * (excess / (excess + headroom * 1.4));
    return clampedRaw.sign * (threshold + damped);
  }

  void _onDragStart(DragStartDetails details, double rowWidth) {
    if (!_canSwipe) return;
    _lastWidth = rowWidth;
    _offsetController.stop();
    _isDragging = true;
    _rawDragOffset = _offsetController.value;
    _activeSign = _rawDragOffset > 0
        ? 1
        : _rawDragOffset < 0
            ? -1
            : 0;
  }

  void _onDragUpdate(
    DragUpdateDetails details,
    double threshold,
    double maxExtent,
    bool disableAnimations,
  ) {
    if (!_isDragging || !_canSwipe) return;

    var nextRaw = _rawDragOffset + details.delta.dx;
    if (nextRaw > 0 && widget.startAction == null) nextRaw = 0.0;
    if (nextRaw < 0 && widget.endAction == null) nextRaw = 0.0;
    _rawDragOffset = nextRaw;

    final visual = _mapRawToVisual(_rawDragOffset, threshold, maxExtent);
    _offsetController.value = visual;

    if (visual.abs() > 0.5) {
      _activeSign = visual > 0 ? 1 : -1;
    }

    final nowArmed = visual.abs() >= threshold;
    if (nowArmed != _thresholdArmed) {
      _thresholdArmed = nowArmed;
      final activeConfig =
          _activeSign > 0 ? widget.startAction : widget.endAction;
      if (activeConfig?.enableHaptics == true) {
        if (nowArmed) {
          HapticFeedback.mediumImpact();
        } else {
          HapticFeedback.selectionClick();
        }
      }
      if (nowArmed && !disableAnimations) {
        _pulseController.forward(from: 0.0);
      }
    }
  }

  Future<void> _onDragEnd(
    DragEndDetails details,
    double rowWidth,
    double threshold,
    bool disableAnimations,
  ) async {
    if (!_isDragging) return;
    _isDragging = false;
    _lastWidth = rowWidth;

    final dx = _offsetController.value;
    final vx = details.velocity.pixelsPerSecond.dx;

    SwipeActionConfig? chosen;
    int sign = 0;

    if (dx >= threshold && widget.startAction != null) {
      chosen = widget.startAction;
      sign = 1;
    } else if (dx <= -threshold && widget.endAction != null) {
      chosen = widget.endAction;
      sign = -1;
    } else if (vx >= _flickVelocityThreshold &&
        dx > 12.0 &&
        widget.startAction != null) {
      chosen = widget.startAction;
      sign = 1;
    } else if (vx <= -_flickVelocityThreshold &&
        dx < -12.0 &&
        widget.endAction != null) {
      chosen = widget.endAction;
      sign = -1;
    }

    if (chosen == null) {
      _thresholdArmed = false;
      await _animateOffsetTo(0.0, velocity: vx, disableAnimations: disableAnimations);
      if (mounted) _activeSign = 0;
      return;
    }

    await _executeAction(chosen, sign, rowWidth, threshold, disableAnimations);
  }

  void _onDragCancel(bool disableAnimations) {
    if (!_isDragging) return;
    _isDragging = false;
    _thresholdArmed = false;
    _animateOffsetTo(0.0, disableAnimations: disableAnimations).then((_) {
      if (mounted) _activeSign = 0;
    });
  }

  Future<void> _executeAction(
    SwipeActionConfig config,
    int sign,
    double rowWidth,
    double threshold,
    bool disableAnimations,
  ) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _activeSign = sign;
    });

    try {
      if (config.enableHaptics) {
        HapticFeedback.lightImpact();
      }

      if (config.confirmAction != null) {
        // Park at a crisp visual detent while waiting for the confirmation dialog
        // instead of holding the entire screen-width row open.
        final detent = sign * threshold;
        await _animateOffsetTo(detent, disableAnimations: disableAnimations);
        if (!mounted) return;

        final confirmed = await config.confirmAction!.call();
        if (!mounted) return;

        if (confirmed != true) {
          _thresholdArmed = false;
          await _animateOffsetTo(0.0, disableAnimations: disableAnimations);
          return;
        }
      }

      if (config.dismissOnConfirm) {
        final exitTarget = sign * (rowWidth + 24.0);
        if (disableAnimations) {
          _offsetController.value = exitTarget;
          _collapseController.value = 0.0;
        } else {
          await _offsetController.animateTo(
            exitTarget,
            duration: const Duration(milliseconds: 190),
            curve: Curves.easeInCubic,
          );
          if (!mounted) return;
          await _collapseController.reverse();
        }
        if (!mounted) return;
        _isDismissed = true;
        config.onTriggered();
      } else {
        // Settle cleanly back to rest BEFORE pushing route / opening sheet so the
        // snap-back animation never collides visually with the incoming route.
        _thresholdArmed = false;
        await _animateOffsetTo(0.0, disableAnimations: disableAnimations);
        if (!mounted) return;
        _activeSign = 0;
        config.onTriggered();
      }
    } finally {
      _rawDragOffset = 0.0;
      _thresholdArmed = false;
      if (mounted && !_isDismissed) {
        if (_offsetController.value == 0.0) {
          _activeSign = 0;
        }
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _animateOffsetTo(
    double target, {
    double velocity = 0.0,
    required bool disableAnimations,
  }) async {
    if (!mounted) return;
    if (disableAnimations) {
      _offsetController.value = target;
      return;
    }

    final current = _offsetController.value;
    if ((current - target).abs() < 0.5) {
      _offsetController.value = target;
      return;
    }

    final clampedVelocity = velocity.clamp(-1400.0, 1400.0);
    final simulation = SpringSimulation(
      _settleSpring,
      current,
      target,
      clampedVelocity,
    );
    await _offsetController.animateWith(simulation);
    if (mounted) {
      _offsetController.value = target;
    }
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final theme = Theme.of(context);
    final effectiveSurfaceColor =
        widget.surfaceColor ?? theme.cardTheme.color ?? theme.colorScheme.surface;

    return SizeTransition(
      sizeFactor: CurvedAnimation(
        parent: _collapseController,
        curve: Curves.easeInOutCubic,
      ),
      alignment: Alignment.topCenter,
      child: ClipRRect(
        borderRadius: widget.borderRadius,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final rowWidth = constraints.maxWidth.isFinite &&
                    constraints.maxWidth > 0
                ? constraints.maxWidth
                : (MediaQuery.maybeSizeOf(context)?.width ?? _lastWidth);
            final threshold = _triggerThresholdFor(rowWidth);
            final maxExtent = _maxExtentFor(rowWidth);

            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart:
                  _canSwipe ? (d) => _onDragStart(d, rowWidth) : null,
              onHorizontalDragUpdate: _canSwipe
                  ? (d) => _onDragUpdate(d, threshold, maxExtent, disableAnimations)
                  : null,
              onHorizontalDragEnd: _canSwipe
                  ? (d) => _onDragEnd(d, rowWidth, threshold, disableAnimations)
                  : null,
              onHorizontalDragCancel:
                  _canSwipe ? () => _onDragCancel(disableAnimations) : null,
              child: AnimatedBuilder(
                animation: Listenable.merge([_offsetController, _pulseScale]),
                builder: (context, child) {
                  final rawDx = _offsetController.value;
                  // During active settle toward zero, clamp against crossing
                  // past zero to prevent any opposite-action flash.
                  final double dx;
                  if (_activeSign > 0) {
                    dx = math.max(0.0, rawDx);
                  } else if (_activeSign < 0) {
                    dx = math.min(0.0, rawDx);
                  } else {
                    dx = rawDx;
                  }

                  final showStart = dx > 0.5 && widget.startAction != null;
                  final showEnd = dx < -0.5 && widget.endAction != null;
                  final absDx = dx.abs();
                  final progress = (absDx / threshold).clamp(0.0, 1.0);
                  final armed = absDx >= threshold - 0.5;
                  final cornerPad = showStart
                      ? math.max(
                          widget.borderRadius.topLeft.x,
                          widget.borderRadius.bottomLeft.x,
                        )
                      : math.max(
                          widget.borderRadius.topRight.x,
                          widget.borderRadius.bottomRight.x,
                        );

                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      if (showStart)
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: (dx + cornerPad).clamp(0.0, rowWidth),
                          child: _ActionPocket(
                            config: widget.startAction!,
                            alignment: Alignment.centerLeft,
                            revealedWidth: dx.clamp(0.0, rowWidth),
                            threshold: threshold,
                            progress: progress,
                            armed: armed,
                            pulseScale: _pulseScale.value,
                            surfaceColor: effectiveSurfaceColor,
                          ),
                        ),
                      if (showEnd)
                        Positioned(
                          right: 0,
                          top: 0,
                          bottom: 0,
                          width: (-dx + cornerPad).clamp(0.0, rowWidth),
                          child: _ActionPocket(
                            config: widget.endAction!,
                            alignment: Alignment.centerRight,
                            revealedWidth: (-dx).clamp(0.0, rowWidth),
                            threshold: threshold,
                            progress: progress,
                            armed: armed,
                            pulseScale: _pulseScale.value,
                            surfaceColor: effectiveSurfaceColor,
                          ),
                        ),
                      Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      ),
                    ],
                  );
                },
                child: widget.wrapForegroundInSurface
                    ? Material(
                        color: effectiveSurfaceColor,
                        borderRadius: widget.foregroundBorderRadius,
                        clipBehavior:
                            widget.foregroundBorderRadius != BorderRadius.zero
                                ? Clip.antiAlias
                                : Clip.none,
                        child: widget.child,
                      )
                    : widget.child,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ActionPocket extends StatelessWidget {
  final SwipeActionConfig config;
  final Alignment alignment;
  final double revealedWidth;
  final double threshold;
  final double progress;
  final bool armed;
  final double pulseScale;
  final Color surfaceColor;

  const _ActionPocket({
    required this.config,
    required this.alignment,
    required this.revealedWidth,
    required this.threshold,
    required this.progress,
    required this.armed,
    required this.pulseScale,
    required this.surfaceColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Interpolate from an opaque tinted track to the full semantic fill as the
    // drag reaches the arming threshold. Keeping the track opaque prevents any
    // bleed from adjacent card borders or parent shadows.
    final Color unarmedBg = Color.alphaBlend(
      config.color.withValues(alpha: isDark ? 0.24 : 0.14),
      surfaceColor,
    );
    final double colorT = Curves.easeOutCubic.transform(
      ((progress - 0.35) / 0.65).clamp(0.0, 1.0),
    );
    final Color currentBg = Color.lerp(unarmedBg, config.color, colorT)!;

    // Derive crisp foreground contrast at every point of the transition:
    // - Armed uses explicit foregroundColor when given, otherwise white for
    //   medium/dark colors (including Crimson Red and Cobalt Edit Blue) and
    //   deep obsidian only when the action fill itself is bright.
    // - While sliding on dark surfaces, keep crisp white; on light surfaces
    //   use the action's hue (deepened when needed for contrast) before
    //   flipping directly to armedContrastFg as the pocket fills.
    final Color armedContrastFg = config.foregroundColor ??
        (ThemeData.estimateBrightnessForColor(config.color) == Brightness.dark
            ? Colors.white
            : const Color(0xFF09090B));
    final bool unarmedBgIsDark =
        ThemeData.estimateBrightnessForColor(unarmedBg) == Brightness.dark;
    final Color unarmedFg;
    if (armedContrastFg == Colors.white) {
      if (unarmedBgIsDark) {
        unarmedFg = Colors.white;
      } else {
        unarmedFg = _contrastRatio(config.color, unarmedBg) >= 3.2
            ? config.color
            : Color.lerp(config.color, Colors.black, 0.28)!;
      }
    } else {
      unarmedFg = _readableAccentOn(
        unarmedBg,
        fallback: unarmedBgIsDark ? Colors.white : const Color(0xFF09090B),
      );
    }

    final bool currentBgIsDark =
        ThemeData.estimateBrightnessForColor(currentBg) == Brightness.dark;
    final Color activeFg;
    if (armed) {
      activeFg = armedContrastFg;
    } else if (armedContrastFg == Colors.white) {
      activeFg = (currentBgIsDark || colorT >= 0.50) ? Colors.white : unarmedFg;
    } else {
      activeFg = currentBgIsDark ? Colors.white : unarmedFg;
    }

    // Reveal the icon gently once enough horizontal space exists, keeping both
    // icon and label strictly inside `[0 .. revealedWidth]` with zero overflow.
    final double contentOpacity = Curves.easeOut.transform(
      ((revealedWidth - 12.0) / 30.0).clamp(0.0, 1.0),
    );
    final double labelOpacity = Curves.easeOut.transform(
      ((progress - 0.55) / 0.40).clamp(0.0, 1.0),
    );
    final double baseScale = 0.76 + (0.24 * progress);
    final double effectiveScale = baseScale * (armed ? pulseScale : 1.0);
    final double pocketExtent = math.min(threshold + 12.0, 96.0);

    return DecoratedBox(
      decoration: BoxDecoration(color: currentBg),
      child: Align(
        alignment: alignment,
        child: ClipRect(
          child: SizedBox(
            width: revealedWidth,
            height: double.infinity,
            child: OverflowBox(
              minWidth: 0,
              maxWidth: pocketExtent,
              alignment: alignment,
              child: SizedBox(
                width: pocketExtent,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Opacity(
                    opacity: contentOpacity,
                    child: Transform.scale(
                      scale: effectiveScale,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              config.icon,
                              color: activeFg,
                              size: 21,
                            ),
                            if (labelOpacity > 0.02) ...[
                              const SizedBox(height: 2),
                              Opacity(
                                opacity: labelOpacity,
                                child: Text(
                                  config.label,
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: activeFg,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.1,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static double _contrastRatio(Color a, Color b) {
    final lumA = a.computeLuminance();
    final lumB = b.computeLuminance();
    final lighter = math.max(lumA, lumB);
    final darker = math.min(lumA, lumB);
    return (lighter + 0.05) / (darker + 0.05);
  }

  Color _readableAccentOn(Color bg, {required Color fallback}) {
    if (_contrastRatio(bg, config.color) >= 3.0) {
      return config.color;
    }
    return fallback;
  }
}
