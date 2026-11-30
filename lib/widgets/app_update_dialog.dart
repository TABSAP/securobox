import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:video_player_app/utils/liquid_colors.dart';
import 'package:video_player_app/widgets/app_brand_icon.dart';
import 'package:video_player_app/widgets/app_spacing.dart';
import 'package:video_player_app/widgets/liquid_glass_surface.dart';

enum AppUpdateAction { later, updated }

/// Shows the compact, premium update prompt. Returns `updated` when the store
/// was opened from a normal prompt, `later` when the user chose Later, or
/// `null` when the barrier/back button dismissed a non-mandatory prompt.
Future<AppUpdateAction?> showAppUpdateDialog(
  BuildContext context, {
  required bool mandatory,
  required Future<bool> Function() onUpdateNow,
}) {
  return showGeneralDialog<AppUpdateAction>(
    context: context,
    barrierDismissible: !mandatory,
    barrierLabel: mandatory ? null : 'Dismiss update',
    barrierColor: LiquidColors.scrim,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (context, animation, secondaryAnimation) =>
        AppUpdateDialog(mandatory: mandatory, onUpdateNow: onUpdateNow),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.mandatory,
    required this.onUpdateNow,
  });

  final bool mandatory;
  final Future<bool> Function() onUpdateNow;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _opening = false;
  String? _error;

  Future<void> _update() async {
    if (_opening) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _opening = true;
      _error = null;
    });

    bool opened;
    try {
      opened = await widget.onUpdateNow();
    } catch (_) {
      opened = false;
    }
    if (!mounted) return;

    if (opened) {
      // Never claim the app was updated: only the store was opened. Normal
      // prompts close; mandatory prompts stay until the user comes back.
      if (!widget.mandatory) {
        Navigator.of(context).pop(AppUpdateAction.updated);
      } else {
        setState(() => _opening = false);
      }
      return;
    }

    setState(() {
      _opening = false;
      _error = 'Could not open the store. Please try again.';
    });
  }

  void _later() {
    if (_opening) return;
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(AppUpdateAction.later);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.mandatory,
      child: Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.xl),
              color: LiquidColors.backgroundMid.withValues(alpha: 0.72),
              boxShadow: [
                BoxShadow(
                  color: LiquidColors.shadow,
                  blurRadius: 40,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            child: LiquidGlassSurface(
              borderRadius: AppRadius.xl,
              blur: 26,
              tintColor: LiquidColors.backgroundMid,
              tintOpacity: 0.92,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AppBrandIcon(size: 54, radius: 14),
                    const SizedBox(height: 14),
                    Semantics(
                      header: true,
                      child: Text(
                        'Update Available',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: LiquidColors.textPrimary,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'A new version of SecuroBox is available. Update now for the latest improvements.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: LiquidColors.textSecondary,
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: LiquidColors.error,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (widget.mandatory)
                      _PrimaryButton(
                        label: 'Update Now',
                        loading: _opening,
                        onPressed: _opening ? null : _update,
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: _SecondaryButton(
                              label: 'Later',
                              onPressed: _opening ? null : _later,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _PrimaryButton(
                              label: 'Update Now',
                              loading: _opening,
                              onPressed: _opening ? null : _update,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    required this.onPressed,
    required this.loading,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.62 : 1,
      child: Container(
        height: 48,
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LiquidColors.primaryGradient,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: LiquidColors.primaryStart.withValues(alpha: 0.32),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(14),
              child: Center(
                child: loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.52 : 1,
      child: Container(
        height: 48,
        width: double.infinity,
        decoration: BoxDecoration(
          color: LiquidColors.textPrimary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: LiquidColors.cardBorder),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(14),
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: LiquidColors.textSecondary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
