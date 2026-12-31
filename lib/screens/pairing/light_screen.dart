import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/domain/aurora_look.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/screens/pairing/aurora_sky.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/shared/app_theme.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The light of a compared chat, large, with its words and the day they were
/// compared.
class LightScreen extends ConsumerWidget {
  final String conversationId;

  const LightScreen({super.key, required this.conversationId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(pairingViewProvider(conversationId)).value;
    final name = ref.watch(channelRowProvider(conversationId)).value?.label;
    final words = view is PairingWords && view.compared ? view : null;
    final day = words?.comparedAt;
    void back() => context.canPop() ? context.pop() : context.go('/');

    Text text(String data, double size, {FontWeight? weight, Color? color}) =>
        Text(
          data,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: size,
            fontWeight: weight,
            height: 1.35,
            color: color ?? PairingColors.text,
          ),
        );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: buildAppTheme(Brightness.dark, colors: AppColors.welcomeDark),
        child: Scaffold(
          backgroundColor: PairingColors.ground,
          body: Stack(
            children: [
              if (words != null)
                Positioned.fill(
                  child: AuroraSky(
                    look: AuroraLook.from(words.light),
                    power: 1.15,
                  ),
                ),
              SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: IconButton(
                        tooltip: 'Back',
                        style: IconButton.styleFrom(
                          backgroundColor: PairingColors.veil,
                          foregroundColor: PairingColors.text,
                        ),
                        icon: const Icon(Icons.arrow_back_ios_new, size: 22),
                        onPressed: back,
                      ),
                    ),
                    if (words != null)
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, box) => SingleChildScrollView(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: box.maxHeight,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const SizedBox(
                                    height: 64,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            Color(0x0007080F),
                                            PairingColors.veil,
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    color: PairingColors.veil,
                                    padding: const EdgeInsets.fromLTRB(
                                      24,
                                      0,
                                      24,
                                      24,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        text(
                                          name == null
                                              ? 'Your light'
                                              : 'Your light with $name',
                                          30,
                                          weight: FontWeight.w700,
                                        ),
                                        const SizedBox(height: 8),
                                        text(
                                          'It is the same on both phones.',
                                          16,
                                          color: PairingColors.soft,
                                        ),
                                        const SizedBox(height: 20),
                                        Semantics(
                                          label:
                                              'Words: ${words.words.join(', ')}',
                                          excludeSemantics: true,
                                          child: text(
                                            '${words.words[0]}, '
                                            '${words.words[1]},\n'
                                            '${words.words[2]}, '
                                            '${words.words[3]}',
                                            24,
                                            weight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            const Icon(
                                              Icons.check,
                                              size: 18,
                                              color: PairingColors.text,
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: text(
                                                day == null
                                                    ? 'Compared'
                                                    : 'Compared on ${day.day} '
                                                          '${_months[day.month - 1]} '
                                                          '${day.year}',
                                                15,
                                                weight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 40),
                                        OutlinedButton(
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: PairingColors.text,
                                            minimumSize: const Size(0, 54),
                                            side: const BorderSide(
                                              color: Color(0xFF8E8E93),
                                            ),
                                          ),
                                          onPressed: back,
                                          child: const Text('Back to the chat'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
