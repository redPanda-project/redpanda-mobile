import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/panda_page.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _nameController = TextEditingController();
  bool _isLoading = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String get _name => _nameController.text.trim();

  bool get _tooLong => limitOwnName(_name) != _name;

  Future<void> _completeOnboarding() async {
    final name = _name;
    if (name.isEmpty || _tooLong || _isLoading) return;

    setState(() => _isLoading = true);

    try {
      await ref.read(profileRepositoryProvider).setOwnName(name);
      if (mounted) GoRouter.of(context).go('/');
    } catch (e) {
      // The text of a database error carries the name.
      debugPrint('Saving the name failed: ${e.runtimeType}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save your name.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PandaPage(
        children: [
          const SheetTitle('What is your name?'),
          const SizedBox(height: 16),
          ValueListenableBuilder(
            valueListenable: _nameController,
            builder: (context, _, _) => TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Your name',
                errorText: _tooLong
                    ? 'Too long: at most $maxOwnNameCharacters characters, '
                          'fewer with emoji.'
                    : null,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => _completeOnboarding(),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Your contacts see this name.',
            style: TextStyle(
              fontSize: 14,
              color: AppColors.welcomeOf(context).soft,
            ),
          ),
          const SizedBox(height: 16),
          ValueListenableBuilder(
            valueListenable: _nameController,
            builder: (context, _, _) => FilledButton(
              onPressed: _isLoading || _tooLong ? null : _completeOnboarding,
              child: const Text('Get Started'),
            ),
          ),
        ],
      ),
    );
  }
}
