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
    final onToggle = isLoading || isSaving ? null : onChanged;
    final inactiveTrack = colorScheme.outline.withValues(alpha: .32);
    return Material(
      color: colorScheme.surface.withValues(alpha: 0),
      child: InkWell(
        onTap: onToggle == null ? null : () => onToggle(!value),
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
              Switch(
                value: value,
                onChanged: onToggle,
                activeTrackColor: colorScheme.primary,
                activeThumbColor: colorScheme.onPrimary,
                inactiveTrackColor: inactiveTrack,
                inactiveThumbColor: colorScheme.onSurfaceVariant,
                trackColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.disabled)
                      ? inactiveTrack
                      : null,
                ),
                thumbColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.disabled)
                      ? colorScheme.outline
                      : null,
                ),
                trackOutlineColor: WidgetStatePropertyAll(
                  colorScheme.surface.withValues(alpha: 0),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
