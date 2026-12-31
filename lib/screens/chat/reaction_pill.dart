import 'package:material_ui/material_ui.dart';
import 'package:redpanda/domain/reaction_choices.dart';
import 'package:redpanda/repositories/reaction_repository.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The reactions at the lower edge of a bubble. It fades in when the first one
/// comes to a bubble already shown, not with a bubble which has one when built.
class ReactionPill extends StatefulWidget {
  /// Null while they are not loaded.
  final MessageReactions? reactions;

  const ReactionPill({super.key, required this.reactions});

  /// How far it reaches into the bubble, less than the bubble's padding.
  static const overlap = 6.0;

  @override
  State<ReactionPill> createState() => _ReactionPillState();
}

class _ReactionPillState extends State<ReactionPill>
    with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );

  @override
  void didUpdateWidget(ReactionPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.reactions?.counts.isEmpty ?? false) &&
        (widget.reactions?.counts.isNotEmpty ?? false) &&
        !MediaQuery.disableAnimationsOf(context)) {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final counts = widget.reactions?.counts;
    if (counts == null || counts.isEmpty) return const SizedBox.shrink();
    final colors = AppColors.of(context);
    final style = TextStyle(fontSize: 14, height: 1.3, color: colors.ink);
    // Read aloud by the bubble.
    return ExcludeSemantics(
      child: FadeTransition(
        opacity: _fade,
        child: Transform.translate(
          offset: const Offset(0, -ReactionPill.overlap),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 8),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: colors.fill,
              border: Border.all(color: colors.bg, width: 2),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Wrap(
              spacing: 8,
              children: [
                for (final MapEntry(key: kind, value: choice)
                    in reactionChoices.entries)
                  if (counts[kind] case final count?)
                    Text(
                      count > 1 ? '${choice.sign} $count' : choice.sign,
                      style: style,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
