import 'package:flutter/material.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/ui/theme/theme.dart';

/// Shared confirmation/information dialog. Existing callers retain two actions;
/// notices can hide cancellation and opt into scrolling for larger text.
Future<bool?> showConfirmationDialog(
  BuildContext context, {
  required String title,
  required String content,
  required String confirmLabel,
  String? cancelLabel,
  bool showCancelButton = true,
  bool scrollable = false,
}) async {
  final l10n = context.l10n;

  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AppActionDialog(
      title: title,
      content: Text(
        content,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 16,
          height: 1.4,
        ),
      ),
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel ?? l10n.cancel,
      onConfirm: () => Navigator.of(dialogContext).pop(true),
      onCancel: showCancelButton
          ? () => Navigator.of(dialogContext).pop(false)
          : null,
      scrollable: scrollable,
    ),
  );
}

class AppActionDialog extends StatelessWidget {
  const AppActionDialog({
    super.key,
    required this.title,
    required this.content,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.onConfirm,
    this.onCancel,
    this.scrollable = false,
  });

  final String title;
  final Widget content;
  final String confirmLabel, cancelLabel;
  final VoidCallback onConfirm;
  final VoidCallback? onCancel;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return AlertDialog(
      scrollable: scrollable,
      backgroundColor: context.scaffoldBackgroundColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: colorScheme.outline.withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      title: Text(
        title,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      ),
      content: content,
      actionsPadding: const EdgeInsets.only(right: 16, bottom: 16),
      actions: [
        if (onCancel != null)
          TextButton(
            onPressed: onCancel,
            style: TextButton.styleFrom(
              foregroundColor: colorScheme.onSurfaceVariant,
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
            child: Text(cancelLabel),
          ),
        FilledButton(
          onPressed: onConfirm,
          style: FilledButton.styleFrom(
            backgroundColor: colorScheme.primary,
            foregroundColor: AppColors.textPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}
