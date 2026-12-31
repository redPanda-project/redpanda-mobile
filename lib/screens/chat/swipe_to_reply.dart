import 'dart:math' show max;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// How far the bubble follows the finger, and from where on letting go counts.
const double _reach = 56;
const double _threshold = 40;

/// The strip at both edges which is left to the way back: the system's, and
/// the drag from the left edge of a page.
const double _edge = 24;

/// Pulling [child] to the right or left and letting go calls [onReply].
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
    if (let && _pulled.abs() >= _threshold) {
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
    final gestures = MediaQuery.systemGestureInsetsOf(context);
    final padding = MediaQuery.paddingOf(context);
    // The page's drag back listens as far as the padding, at a notch.
    final left = max(_edge, max(gestures.left, padding.left));
    final right = max(_edge, max(gestures.right, padding.right));
    final width = MediaQuery.sizeOf(context).width;
    return RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        _PullRecognizer: GestureRecognizerFactoryWithHandlers<_PullRecognizer>(
          _PullRecognizer.new,
          (recognizer) => recognizer
            ..from = left
            ..to = width - right
            ..onStart = (_) {
              _dragging = true;
            }
            ..onUpdate = (details) {
              setState(() {
                _pulled = (_pulled + details.delta.dx).clamp(-_reach, _reach);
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
            // On the side which the bubble leaves free.
            Positioned(
              left: pulled < 0 ? null : 12,
              right: pulled < 0 ? 12 : null,
              top: 0,
              bottom: 0,
              child: ExcludeSemantics(
                child: Opacity(
                  opacity: (pulled.abs() / _threshold).clamp(0, 1),
                  child: Transform.flip(
                    flipX: pulled < 0,
                    child: Icon(Icons.reply, size: 20, color: colors.soft),
                  ),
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
  double from = _edge;
  double to = double.infinity;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event.position.dx > from &&
      event.position.dx < to &&
      super.isPointerAllowed(event);
}
