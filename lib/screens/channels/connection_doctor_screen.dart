import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/section_title.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Verbindungs-Doctor (T25): runs the per-channel diagnostic stages
/// sequentially and renders each with a traffic-light dot, its runtime and a
/// human-readable detail — never a silent fail. All logic lives in the light
/// client's [RedPandaClient.runChannelDoctor]; this screen only renders.
class ConnectionDoctorScreen extends ConsumerStatefulWidget {
  final String conversationId;

  const ConnectionDoctorScreen({super.key, required this.conversationId});

  @override
  ConsumerState<ConnectionDoctorScreen> createState() =>
      _ConnectionDoctorScreenState();
}

class _ConnectionDoctorScreenState
    extends ConsumerState<ConnectionDoctorScreen> {
  bool _running = false;
  ChannelDoctorReport? _report;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() {
      _running = true;
      _report = null;
    });
    final client = ref.read(redPandaClientProvider);
    final report = await client.runChannelDoctor(widget.conversationId);
    if (!mounted) return;
    setState(() {
      _running = false;
      _report = report;
    });
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final name = ref
        .watch(channelRowProvider(widget.conversationId))
        .value
        ?.label;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: twoLineToolbarHeight(context),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Text(
              'Connection doctor',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              name == null
                  ? 'Step-by-step checks of the chat'
                  : 'Testing the chat with $name',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Each stage runs one after another. A tick means healthy, a '
              'triangle means limited, an exclamation mark in a circle means '
              'it needs attention.',
            ),
          ),
          if (report != null)
            for (final stage in report.stages) _StageTile(stage: stage),
          if (_running)
            const ListTile(
              leading: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              title: Text('Running checks…'),
              subtitle: Text('The loopback stage can take up to 60 s.'),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: FilledButton.icon(
            onPressed: _running ? null : _run,
            icon: const Icon(Icons.refresh),
            label: Text(report == null ? 'Run' : 'Run again'),
          ),
        ),
      ),
    );
  }
}

/// One diagnostic stage row: traffic-light dot, name + runtime, detail.
class _StageTile extends StatelessWidget {
  final DoctorStage stage;

  const _StageTile({required this.stage});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (color, icon, state) = switch (stage.status) {
      DoctorStatus.ok => (colors.ok, Icons.check_circle_outline, 'OK'),
      DoctorStatus.warn => (
        colors.attention,
        Icons.warning_amber_outlined,
        'Limited',
      ),
      DoctorStatus.fail => (
        colors.error,
        Icons.error_outline,
        'Needs attention',
      ),
    };
    return ListTile(
      leading: Icon(icon, color: color, semanticLabel: state),
      title: Row(
        children: [
          Expanded(child: Text(stage.name)),
          Text(
            _fmtRuntime(stage.durationMs),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.soft),
          ),
        ],
      ),
      subtitle: Text(stage.detail),
    );
  }

  static String _fmtRuntime(int ms) =>
      ms < 1000 ? '$ms ms' : '${(ms / 1000).toStringAsFixed(1)} s';
}
