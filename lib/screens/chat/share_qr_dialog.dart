import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:redpanda/shared/app_theme.dart';

class ShareChannelDialog extends StatelessWidget {
  final String channelName;
  final String qrData;

  const ShareChannelDialog({
    super.key,
    required this.channelName,
    required this.qrData,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text("Share $channelName"),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text("Scan this QR code to join the chat"),
          const SizedBox(height: 20),
          SizedBox(
            width: 200,
            height: 200,
            child: QrImageView(
              data: qrData,
              version: QrVersions.auto,
              size: 200.0,
              // Dark on white in both modes, or a scanner cannot read it.
              backgroundColor: AppColors.light.sheet,
              eyeStyle: QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: AppColors.light.ink,
              ),
              dataModuleStyle: QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: AppColors.light.ink,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text("Chat code", style: Theme.of(context).textTheme.labelSmall),
          SelectableText(
            qrData,
            style: const TextStyle(fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text("Close"),
        ),
      ],
    );
  }
}
