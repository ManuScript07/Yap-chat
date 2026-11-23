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
    this.horizontalPadding = 16,
    this.leadingIconOffset = 0,
    this.switchPadding,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool isLoading;
  final bool isSaving;
  final double horizontalPadding;
  final double leadingIconOffset;
  final EdgeInsetsGeometry? switchPadding;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final onToggle = isLoading || isSaving ? null : onChanged;
    final inactiveTrack = colorScheme.outline.withValues(alpha: .32);
    final leading = Icon(icon, color: colorScheme.onSurface, size: 32);
    final safe = MediaQuery.paddingOf(context);
    return Material(
      color: colorScheme.surface.withValues(alpha: 0),
      child: InkWell(
        onTap: onToggle == null ? null : () => onToggle(!value),
        borderRadius: BorderRadius.zero,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding + safe.left,
            6,
            horizontalPadding + safe.right,
            6,
          ),
          child: Row(
            children: [
              if (leadingIconOffset == 0)
                leading
              else
                Transform.translate(
                  offset: Offset(
                    Directionality.of(context) == TextDirection.ltr
                        ? leadingIconOffset
                        : -leadingIconOffset,
                    0,
                  ),
                  child: leading,
                ),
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
                padding: switchPadding,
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
