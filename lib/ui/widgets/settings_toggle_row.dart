import 'package:flutter/material.dart';
import 'package:yap_chat/core/core.dart';

class SettingsToggleRow extends StatelessWidget {
  const SettingsToggleRow({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.isLoading = false,
    this.isSaving = false,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool isLoading;
  final bool isSaving;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return Material(
      color: colorScheme.surface.withValues(alpha: 0),
      child: InkWell(
        onTap: isLoading || isSaving || onChanged == null
            ? null
            : () => onChanged!(!value),
        borderRadius: BorderRadius.zero,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16 + MediaQuery.paddingOf(context).left,
            6,
            16 + MediaQuery.paddingOf(context).right,
            6,
          ),
          child: Row(
            children: [
              Icon(icon, color: colorScheme.onSurface, size: 32),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title.toLowerCase(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    letterSpacing: .5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IgnorePointer(
                ignoring: isLoading || isSaving || onChanged == null,
                child: Switch(
                  value: value,
                  onChanged: onChanged,
                  activeTrackColor: colorScheme.primary,
                  activeThumbColor: colorScheme.onPrimary,
                  inactiveTrackColor: colorScheme.surface.withValues(
                    alpha: .18,
                  ),
                  inactiveThumbColor: colorScheme.onSurfaceVariant,
                  trackOutlineColor: WidgetStatePropertyAll(
                    colorScheme.surface.withValues(alpha: 0),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
