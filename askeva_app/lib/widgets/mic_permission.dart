import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:record/record.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Gets microphone access before a voice note, asking the system the first
/// time and offering a shortcut to Settings once access has been turned off.
///
/// Asks through the recorder plugin rather than permission_handler: on iOS
/// permission_handler only includes its microphone check when a build flag is
/// set, and when it isn't, it answers "denied" without ever showing the
/// system prompt.
Future<bool> ensureMicPermission(BuildContext context, AudioRecorder recorder) async {
  if (await recorder.hasPermission()) return true;
  if (!context.mounted) return false;
  final openSettings = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text('Microphone access is off',
          style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
      content: Text(
        'To record voice notes, allow AskEva to use the microphone in Settings.',
        style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2, height: 1.4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text('Not now', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3)),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text('Open Settings', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.evaGreenDeep)),
        ),
      ],
    ),
  );
  if (openSettings == true) await openAppSettings();
  return false;
}
