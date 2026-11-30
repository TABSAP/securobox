import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:video_player_app/config/app_release_config.dart';
import 'package:video_player_app/models/app_update_models.dart';
import 'package:video_player_app/security_settings/decoy_setup_screen.dart';
import 'package:video_player_app/utils/app_update_controller.dart';
import 'package:video_player_app/utils/app_update_messages.dart';
import 'package:video_player_app/utils/liquid_colors.dart';
import 'package:video_player_app/widgets/app_brand_icon.dart';
import 'package:video_player_app/widgets/app_section_header.dart';
import 'package:video_player_app/widgets/app_spacing.dart';
import 'package:video_player_app/widgets/app_update_dialog.dart';
import 'package:video_player_app/widgets/liquid_glass_surface.dart';
import 'package:video_player_app/widgets/liquid_glass_button.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: LiquidColors.systemOverlayStyle,
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back_rounded,
            color: theme.colorScheme.onSurface,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'About',
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          20,
          8,
          20,
          MediaQuery.paddingOf(context).bottom + 100,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context),
            AppSpace.h32,
            const AppSectionHeader(label: 'What is SecuroBox'),
            _whatIsCard(),
            AppSpace.h24,
            const AppSectionHeader(label: 'How it keeps you safe'),
            _securityInfoCard(),
            AppSpace.h32,
            _rateButton(),
            AppSpace.h24,
            Center(
              child: Text(
                'Made with care for your privacy.',
                style: TextStyle(
                  color: LiquidColors.textTertiary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Column(
      children: [
        const AppBrandIcon(size: 72, radius: 18, showShadow: false),
        AppSpace.h16,
        Text(
          'SecuroBox',
          style: TextStyle(
            color: LiquidColors.textPrimary,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
        ),
        AppSpace.h4,
        Text(
          'Your private, on-device vault.',
          style: TextStyle(
            color: LiquidColors.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        AppSpace.h12,
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, snap) {
            final v = snap.hasData
                ? '${snap.data!.version} (${snap.data!.buildNumber})'
                : '...';
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () {
                HapticFeedback.heavyImpact();
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DecoySetupScreen()),
                );
              },
              child: LiquidGlassSurface(
                borderRadius: 24,
                blur: 12,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  'Version $v',
                  style: TextStyle(
                    color: LiquidColors.textSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
            );
          },
        ),
        AppSpace.h8,
        const _UpdateCheckButton(),
      ],
    );
  }

  Widget _whatIsCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SecuroBox encrypts your videos, photos, audio, and documents on '
            'this device. Vault files are never sent to our servers, and the '
            'app does not show ads or require a subscription.',
            style: TextStyle(
              color: LiquidColors.textSecondary,
              fontSize: 13.5,
              height: 1.5,
            ),
          ),
          AppSpace.h16,
          _factRow(
            Icons.wifi_off_rounded,
            'Vault stays on device',
            'No ads, tracking, or subscription required.',
          ),
          AppSpace.h12,
          _factRow(
            Icons.do_not_disturb_on_outlined,
            'No account required',
            'Ad consent and privacy choices are managed by Google UMP.',
          ),
          AppSpace.h12,
          _factRow(
            Platform.isIOS ? Icons.phone_iphone_rounded : Icons.android_rounded,
            Platform.isIOS ? 'Built for iPhone' : 'Built for Android & iOS',
            Platform.isIOS
                ? 'Designed for iPhone. Requires iOS 15.5 or later.'
                : 'Designed for phones. Requires Android 5.0 or later.',
          ),
        ],
      ),
    );
  }

  Widget _securityInfoCard() {
    const points = <String>[
      'AES-256-CTR encryption for every file at rest',
      'PIN hashed with PBKDF2-HMAC-SHA256 (600,000 rounds)',
      'Hash and master key stored in the OS Keychain / Keystore',
      'PIN controls app access; it does not wrap the vault key',
      'Random UUID filenames. Original filenames are not exposed.',
      'Vault files excluded from system backup; encrypted export is available',
      'Biometric verification via the OS BiometricPrompt',
      'Escalating cooldown after repeated wrong PINs',
      'No vault cloud sync; ad traffic is disclosed in the privacy policy',
    ];
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < points.length; i++) ...[
            _featureRow(points[i]),
            if (i < points.length - 1) AppSpace.h12,
          ],
          AppSpace.h16,
          Row(
            children: [
              Icon(
                Icons.lock_clock_rounded,
                color: LiquidColors.textSecondary,
                size: 15,
              ),
              AppSpace.w8,
              Expanded(
                child: Text(
                  'Every security feature works without an internet connection.',
                  style: TextStyle(
                    color: LiquidColors.textTertiary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rateButton() {
    return LiquidGlassButton(
      label: 'Rate SecuroBox',
      icon: Icons.star_rounded,
      onPressed: () async {
        HapticFeedback.lightImpact();
        final url = Uri.parse(AppReleaseConfig.androidStoreUrl);
        if (await canLaunchUrl(url)) {
          await launchUrl(url, mode: LaunchMode.externalApplication);
        }
      },
    );
  }

  Widget _card({required Widget child}) {
    return LiquidGlassSurface(
      borderRadius: AppRadius.lg,
      blur: 18,
      padding: const EdgeInsets.all(16),
      child: child,
    );
  }

  Widget _factRow(IconData icon, String title, String subtitle) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: LiquidColors.textPrimary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(11),
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: LiquidColors.textSecondary, size: 17),
        ),
        AppSpace.w12,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  title,
                  style: TextStyle(
                    color: LiquidColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              AppSpace.h4,
              Text(
                subtitle,
                style: TextStyle(
                  color: LiquidColors.textSecondary,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _featureRow(String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            Icons.check_rounded,
            color: LiquidColors.textSecondary,
            size: 17,
          ),
        ),
        AppSpace.w8,
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: LiquidColors.textSecondary,
              fontSize: 13,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}

class _UpdateCheckButton extends StatefulWidget {
  const _UpdateCheckButton();

  @override
  State<_UpdateCheckButton> createState() => _UpdateCheckButtonState();
}

enum _UpdateStatusKind { none, success, error }

class _UpdateCheckButtonState extends State<_UpdateCheckButton> {
  bool _busy = false;
  String? _statusMessage;
  _UpdateStatusKind _statusKind = _UpdateStatusKind.none;
  bool _canRetry = false;

  Future<void> _check() async {
    if (_busy) return;
    HapticFeedback.lightImpact();
    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusKind = _UpdateStatusKind.none;
      _canRetry = false;
    });
    try {
      final result = await AppUpdateController.instance.checkManually();
      if (!mounted) return;

      if (result.hasUpdate) {
        final prompt = result.prompt!;
        final action = await showAppUpdateDialog(
          context,
          mandatory: prompt.mandatory,
          onUpdateNow: () => AppUpdateController.instance.openStore(prompt),
        );
        if (!prompt.mandatory &&
            (action == null || action == AppUpdateAction.later)) {
          await AppUpdateController.instance.rememberLater(prompt);
        }
        return;
      }

      if (!mounted) return;
      setState(() {
        if (result.status == UpdateCheckStatus.upToDate) {
          _statusKind = _UpdateStatusKind.success;
          _statusMessage = 'You’re on the latest version.';
          _canRetry = false;
        } else {
          _statusKind = _UpdateStatusKind.error;
          _statusMessage = manualUpdateErrorMessage(result.reason);
          _canRetry = manualUpdateCanRetry(result.reason);
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Color get _statusColor => switch (_statusKind) {
    _UpdateStatusKind.success => LiquidColors.success,
    _UpdateStatusKind.error => LiquidColors.error,
    _UpdateStatusKind.none => LiquidColors.textSecondary,
  };

  IconData get _statusIcon => switch (_statusKind) {
    _UpdateStatusKind.success => Icons.check_circle_outline_rounded,
    _UpdateStatusKind.error => Icons.error_outline_rounded,
    _UpdateStatusKind.none => Icons.info_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton.icon(
            onPressed: _busy ? null : _check,
            style: TextButton.styleFrom(
              foregroundColor: LiquidColors.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              visualDensity: VisualDensity.compact,
            ),
            icon: _busy
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: LiquidColors.textSecondary,
                    ),
                  )
                : const Icon(Icons.refresh_rounded, size: 16),
            label: Text(
              _busy ? 'Checking for updates…' : 'Check for updates',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: _statusMessage == null
                ? const SizedBox.shrink(key: ValueKey('no-update-status'))
                : Padding(
                    key: ValueKey(_statusMessage),
                    padding: const EdgeInsets.only(top: 10),
                    child: _statusCard(),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _statusCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: LiquidColors.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: LiquidColors.cardBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(_statusIcon, color: _statusColor, size: 18),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              _statusMessage!,
              style: TextStyle(
                color: LiquidColors.textSecondary,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ),
          if (_canRetry) ...[
            const SizedBox(width: 4),
            TextButton(
              onPressed: _busy ? null : _check,
              style: TextButton.styleFrom(
                foregroundColor: LiquidColors.textPrimary,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: const Text(
                'Retry',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
