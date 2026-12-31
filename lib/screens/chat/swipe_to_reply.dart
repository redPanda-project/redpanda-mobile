import 'dart:math' show max;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// How far the bubble follows the finger, and from where on letting go counts.
const double _reach = 56;
const double _threshold = 40;

/// The strip at the left edge which is left to the system's way back.
const double _edge = 24;

/// Pulling [child] to the right and letting go calls [onReply].
class SwipeToReply extends StatefulWidget {
  final VoidCallback onReply;
  final Widget child;

  const SwipeToReply({super.key, required this.onReply, required this.child});

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> {
  double _pulled = 0;
  bool _dragging = false;

  void _end({required bool let}) {
    if (let && _pulled >= _threshold) {
      HapticFeedback.lightImpact();
      widget.onReply();
    }
    setState(() {
      _pulled = 0;
      _dragging = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final edge = max(_edge, MediaQuery.systemGestureInsetsOf(context).left);
    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        _PullRecognizer: GestureRecognizerFactoryWithHandlers<_PullRecognizer>(
          _PullRecognizer.new,
          (recognizer) => recognizer
            ..edge = edge
            ..onStart = (_) {
              _dragging = true;
            }
            ..onUpdate = (details) {
              setState(() {
                _pulled = (_pulled + details.delta.dx).clamp(0, _reach);
              });
            }
            ..onEnd = (_) {
              _end(let: true);
            }
            ..onCancel = () {
              if (_dragging) _end(let: false);
            },
        ),
      },
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: _pulled),
        duration: _dragging ? Duration.zero : const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        builder: (context, pulled, child) => Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 12,
              top: 0,
              bottom: 0,
              child: ExcludeSemantics(
                child: Opacity(
                  opacity: (pulled / _threshold).clamp(0, 1),
                  child: Icon(Icons.reply, size: 20, color: colors.soft),
                ),
              ),
            ),
            Transform.translate(offset: Offset(pulled, 0), child: child),
          ],
        ),
        child: widget.child,
      ),
    );
  }
}

class _PullRecognizer extends HorizontalDragGestureRecognizer {
  double edge = _edge;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event.position.dx > edge && super.isPointerAllowed(event);
}
