import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// What is shown of a message somebody answers: who wrote it and one line.
/// [name] is null if the message is not in this chat.
typedef Quote = ({String? name, String text});

const missingQuote = (name: null, text: 'Message not available');

TextStyle _style(Color color, {bool bold = false}) => TextStyle(
  fontSize: 13,
  height: 1.3,
  color: color,
  fontWeight: bold ? FontWeight.w700 : null,
);

/// One line of [text], ended where it does not fit.
Widget _line(String text, TextStyle style) => Text(
  text.replaceAll(RegExp(r'\s+'), ' '),
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: style,
);

Widget _barred(Color bar, Widget child) => DecoratedBox(
  decoration: BoxDecoration(
    border: Border(left: BorderSide(color: bar, width: 3)),
  ),
  child: Padding(padding: const EdgeInsets.only(left: 11), child: child),
);

/// The quote at the top of a bubble. It is as high for a message which is not
/// there as for one which is, so nothing moves.
class QuoteBox extends StatelessWidget {
  final Quote quote;
  final Color color;
  final Color bar;

  /// Goes to the quoted message. Read aloud the bubble has an action for it.
  final VoidCallback? onTap;

  /// Read aloud before the quote.
  final String? sender;

  const QuoteBox({
    super.key,
    required this.quote,
    required this.color,
    required this.bar,
    this.onTap,
    this.sender,
  });

  @override
  Widget build(BuildContext context) {
    final name = quote.name;
    final said = name == null ? quote.text : 'Reply to $name: ${quote.text}';
    return Semantics(
      label: sender == null ? said : '$sender\n$said',
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: _barred(
            bar,
            name == null
                ? Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      // Holds the two lines of a quote.
                      Opacity(
                        opacity: 0,
                        child: Text(' \n ', style: _style(color)),
                      ),
                      Text(
                        quote.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _style(color),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _line(name, _style(color, bold: true)),
                      _line(quote.text, _style(color)),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Above the field: what the next message answers, with the cross.
class ReplyPreview extends StatelessWidget {
  final Quote quote;
  final VoidCallback onCancel;

  const ReplyPreview({super.key, required this.quote, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 2, 2),
      child: Row(
        children: [
          Expanded(
            child: MergeSemantics(
              child: _barred(
                colors.accent,
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _line(
                      'Reply to ${quote.name}',
                      _style(colors.ink, bold: true),
                    ),
                    _line(quote.text, _style(colors.soft)),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Cancel reply',
            color: colors.soft,
            icon: const Icon(Icons.close),
            onPressed: onCancel,
          ),
        ],
      ),
    );
  }
}
