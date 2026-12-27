import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nes_ui/nes_ui.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:window_manager/window_manager.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/timer_provider.dart';
import '../providers/localization_provider.dart';
import '../providers/theme_provider.dart';
import '../services/donation_service.dart';
import '../services/storage_service.dart';
import '../services/web_server_service.dart';
import '../models/donation_record.dart';
import '../widgets/app_widgets.dart';
import 'settings_screen.dart';
import 'style_generator_screen.dart';

/// Главный экран приложения DonatonTimer.
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WindowListener {
  final TextEditingController _hoursController = TextEditingController();
  final TextEditingController _minutesController = TextEditingController();
  final TextEditingController _secondsController = TextEditingController();
  final TextEditingController _addMinutesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _initWindowCloseHandler();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final webServer = context.read<WebServerService?>();
      if (webServer != null && webServer.hasOldPortsWarning) {
        _showOldPortsWarning();
      }
    });
  }

  Future<void> _initWindowCloseHandler() async {
    try {
      await windowManager.setPreventClose(true);
    } catch (_) {}
  }

  void _showOldPortsWarning() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => Dialog(
        child: AppPanel(
          label: 'Внимание!',
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(iconData: NesIcons.exclamationMarkBlock, size: const Size(48, 48)),
                const SizedBox(height: 16),
                const Text(
                  'Обнаружены старые настройки портов (8080/4040).\n\n'
                  'Они могут конфликтовать со Streamer.bot или другими программами.\n'
                  'Нажмите кнопку ниже, чтобы автоматически применить новые порты (7575/3434).',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 24),
                AppButton.text(
                  type: NesButtonType.success,
                  text: 'Исправить порты',
                  onPressed: () {
                    final webServer = context.read<WebServerService?>();
                    final donationService = context.read<DonationService?>();
                    if (webServer != null && donationService != null) {
                      webServer.hasOldPortsWarning = false;
                      
                      final currentSettings = donationService.settings;
                      final newSettings = currentSettings.copyWith(
                        httpPort: 7575,
                        wsPort: 3434,
                      );
                      donationService.updateSettings(newSettings);
                      webServer.restartServers(httpPort: 7575, wsPort: 3434);
                    }
                    Navigator.of(context).pop();
                    
                    AppSnackbar.show(
                      context,
                      text: 'Порты успешно обновлены!',
                      type: NesSnackbarType.success,
                    );
                  },
                ),
                const SizedBox(height: 8),
                AppButton.text(
                  type: NesButtonType.normal,
                  text: 'Игнорировать',
                  onPressed: () {
                    final webServer = context.read<WebServerService?>();
                    if (webServer != null) {
                      webServer.hasOldPortsWarning = false;
                    }
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }


  @override
  void dispose() {
    windowManager.removeListener(this);
    _hoursController.dispose();
    _minutesController.dispose();
    _secondsController.dispose();
    _addMinutesController.dispose();
    super.dispose();
  }

  bool _isClosing = false;

  @override
  void onWindowClose() async {
    if (_isClosing) return;
    _isClosing = true;

    final storageService = context.read<StorageService?>();
    final donationService = context.read<DonationService?>();

    if (storageService != null && donationService != null) {
      final neverShow = storageService.loadNeverShowSupportPrompt();
      final lastPrompt = storageService.loadLastSupportPromptDate();
      final sessionDonations = donationService.sessionTotalRub;

      final isFourDaysPassed = lastPrompt == null ||
          DateTime.now().difference(lastPrompt).inDays >= 4;

      if (!neverShow && isFourDaysPassed && sessionDonations >= 1000) {
        final localization = context.read<LocalizationProvider>();
        await _showSupportExitDialog(localization, storageService);
        await _closeApp();
        return;
      }
    }

    await _closeApp();
  }

  Future<void> _closeApp() async {
    try {
      await windowManager.setPreventClose(false);
      await windowManager.close();
    } catch (_) {}
    exit(0);
  }

  Future<void> _showSupportExitDialog(
    LocalizationProvider localization,
    StorageService storageService,
  ) async {
    bool dontShowAgain = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          child: AppPanel(
            label: localization.tr('stream_success_title'),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/pepeD.gif',
                      width: 72,
                      height: 72,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      localization.tr('stream_success_desc'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13, height: 1.4),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        AppButton.text(
                          type: NesButtonType.primary,
                          text: 'CloudTips',
                          onPressed: () => launchUrl(
                            Uri.parse('https://pay.cloudtips.ru/p/cf634f74'),
                            mode: LaunchMode.externalApplication,
                          ),
                        ),
                        AppButton.text(
                          type: NesButtonType.normal,
                          text: 'Dalink',
                          onPressed: () => launchUrl(
                            Uri.parse('https://dalink.to/mjk3y'),
                            mode: LaunchMode.externalApplication,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () {
                          setDialogState(() => dontShowAgain = !dontShowAgain);
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: Checkbox(
                                value: dontShowAgain,
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                onChanged: (val) {
                                  setDialogState(() => dontShowAgain = val ?? false);
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              localization.tr('dont_show_again'),
                              style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(context).brightness == Brightness.dark
                                    ? Colors.grey.shade400
                                    : Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    AppButton.text(
                      type: NesButtonType.warning,
                      text: localization.tr('close_timer'),
                      onPressed: () {
                        Navigator.of(dialogContext).pop();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    try {
      await storageService.saveLastSupportPromptDate(DateTime.now());
      if (dontShowAgain) {
        await storageService.saveNeverShowSupportPrompt(true);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final timer = context.watch<TimerProvider>();
    final localization = context.watch<LocalizationProvider>();
    final theme = context.watch<ThemeProvider>();
    final donationService = context.watch<DonationService?>();

    return Scaffold(
      appBar: theme.isClassic ? _buildClassicAppBar(localization, theme) : null,
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!theme.isClassic) ...[
              _buildHeader(localization, theme),
              const SizedBox(height: 16),
            ],

            // Timer display
            _buildTimerDisplay(timer),
            const SizedBox(height: 16),

            // Timer controls
            _buildTimerControls(timer, localization),
            const SizedBox(height: 16),

            // Quick time buttons
            _buildQuickTimeButtons(timer, localization),
            const SizedBox(height: 16),

            // Set time section
            _buildSetTimeSection(timer, localization),
            const SizedBox(height: 16),

            // Statistics section
            if (donationService != null)
              _buildStatisticsSection(donationService, localization),
          ],
        ),
      ),
    );
  }

  /// Builds a styled tooltip wrapping the given child.
  Widget _buildTooltip({required String message, required Widget child}) {
    if (context.watch<ThemeProvider>().isClassic) {
      return Tooltip(message: message, child: child);
    }
    return Tooltip(
      message: message,
      waitDuration: Duration.zero,
      showDuration: const Duration(seconds: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF6C63FF), width: 1.5),
        boxShadow: const [
          BoxShadow(
            color: Color(0x886C63FF),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
      ),
      textStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.3,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: child,
    );
  }

  /// Restores the standard Material toolbar used by the v2 interface.
  PreferredSizeWidget _buildClassicAppBar(
    LocalizationProvider localization,
    ThemeProvider theme,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppBar(
      leading: IconButton(
        tooltip: localization.tr('tooltip_theme'),
        icon: Icon(isDark ? Icons.light_mode : Icons.dark_mode),
        onPressed: () => theme.setThemeMode(
          isDark ? ThemeMode.light : ThemeMode.dark,
        ),
      ),
      title: Text(localization.tr('app_title')),
      actions: [
        IconButton(
          tooltip: localization.tr('tooltip_copy_obs'),
          icon: const Icon(Icons.live_tv),
          onPressed: () => _copyObsUrl(localization),
        ),
        IconButton(
          tooltip: localization.tr('tooltip_qr_code'),
          icon: const Icon(Icons.qr_code),
          onPressed: () => _showQrCodeDialog(localization),
        ),
        IconButton(
          tooltip: localization.tr('tooltip_style_generator'),
          icon: const Icon(Icons.palette_outlined),
          onPressed: _openStyleGenerator,
        ),
        IconButton(
          tooltip: localization.tr('tooltip_language'),
          icon: const Icon(Icons.language),
          onPressed: () => localization.toggleLanguage(),
        ),
        IconButton(
          tooltip: localization.tr('tooltip_settings'),
          icon: const Icon(Icons.settings_outlined),
          onPressed: _openSettings,
        ),
        IconButton(
          tooltip: localization.tr('tooltip_about'),
          icon: const Icon(Icons.info_outline),
          onPressed: () => _showAboutDialog(localization),
        ),
      ],
    );
  }

  /// Builds the header with app title and theme toggle.
  Widget _buildHeader(LocalizationProvider localization, ThemeProvider theme) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 12,
      children: [
        Text(
          localization.tr('app_title'),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            // Copy OBS overlay URL button
            _buildTooltip(
              message: localization.tr('tooltip_copy_obs'),
              child: AppButton.icon(
                type: NesButtonType.normal,
                icon: NesIcons.tv,
                onPressed: () => _copyObsUrl(localization),
              ),
            ),
            // About button
            _buildTooltip(
              message: localization.tr('tooltip_about'),
              child: AppButton.icon(
                type: NesButtonType.normal,
                icon: NesIcons.questionMark,
                onPressed: () => _showAboutDialog(localization),
              ),
            ),
            // QR Code button for mobile control
            _buildTooltip(
              message: localization.tr('tooltip_qr_code'),
              child: AppButton.icon(
                type: NesButtonType.normal,
                icon: NesIcons.camera,
                onPressed: () => _showQrCodeDialog(localization),
              ),
            ),
            // CSS Generator button
            _buildTooltip(
              message: localization.tr('tooltip_style_generator'),
              child: AppButton.icon(
                type: NesButtonType.normal,
                icon: NesIcons.edit,
                onPressed: () => _openStyleGenerator(),
              ),
            ),
            // Settings button
            _buildTooltip(
              message: localization.tr('tooltip_settings'),
              child: AppButton.icon(
                type: NesButtonType.normal,
                icon: NesIcons.wrench,
                onPressed: () => _openSettings(),
              ),
            ),
            // Language toggle
            _buildTooltip(
              message: localization.tr('tooltip_language'),
              child: AppButton.icon(
                type: NesButtonType.normal,
                icon: NesIcons.rename,
                onPressed: () => localization.toggleLanguage(),
              ),
            ),
            // Theme toggle
            _buildTooltip(
              message: localization.tr('tooltip_theme'),
              child: AppButton.icon(
                type: NesButtonType.normal,
                icon: theme.isDarkMode ? NesIcons.sun : NesIcons.moon,
                onPressed: () => theme.toggleTheme(),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Shows the About dialog with app information.
  void _showAboutDialog(LocalizationProvider localization) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        child: SingleChildScrollView(
          child: AppPanel(
            label: localization.tr('about_title'),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // App icon/logo
                  AppIcon(iconData: NesIcons.gamepad, size: const Size(64, 64)),
                  const SizedBox(height: 16),

                  // App name and version
                  Text(
                    localization.tr('app_title'),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Description
                  Text(
                    localization.tr('app_description'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 24),

                  // Features section
                  AppPanel(
                    label: localization.tr('features'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildFeatureItem(
                            NesIcons.check,
                            localization.tr('feature_multi_service'),
                          ),
                          const SizedBox(height: 8),
                          _buildFeatureItem(
                            NesIcons.check,
                            localization.tr('feature_obs_overlay'),
                          ),
                          const SizedBox(height: 8),
                          _buildFeatureItem(
                            NesIcons.check,
                            localization.tr('feature_mobile_control'),
                          ),
                          const SizedBox(height: 8),
                          _buildFeatureItem(
                            NesIcons.check,
                            localization.tr('feature_sound_alerts'),
                          ),
                          const SizedBox(height: 8),
                          _buildFeatureItem(
                            NesIcons.check,
                            localization.tr('feature_auto_save'),
                          ),
                          const SizedBox(height: 8),
                          _buildFeatureItem(
                            NesIcons.check,
                            localization.tr('feature_streamer_bot'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Changelog section
                  AppPanel(
                    label: localization.tr('changelog'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        localization.tr('changelog_v3'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Author info
                  Text(
                    '${localization.tr('author')}: MjKey',
                    style: const TextStyle(
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${localization.tr('version')}: 3.0.10',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 24),

                  // Close button
                  AppButton.text(
                    type: NesButtonType.primary,
                    text: localization.tr('ok_understood'),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Builds a feature item with icon and text.
  Widget _buildFeatureItem(NesIconData icon, String text) {
    return Row(
      children: [
        AppIcon(iconData: icon, size: const Size(16, 16)),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
      ],
    );
  }

  /// Copies the OBS overlay URL to clipboard.
  void _copyObsUrl(LocalizationProvider localization) {
    final webServer = context.read<WebServerService?>();
    if (webServer == null) {
      AppSnackbar.show(
        context,
        text: localization.tr('error'),
        type: NesSnackbarType.error,
      );
      return;
    }

    final obsUrl = webServer.getTimerUrl();
    Clipboard.setData(ClipboardData(text: obsUrl));

    AppSnackbar.show(
      context,
      text: localization.tr('link_copied'),
      type: NesSnackbarType.success,
    );
  }

  /// Opens the settings screen.
  void _openSettings() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (context) => const SettingsScreen()));
  }

  /// Opens the style generator screen.
  void _openStyleGenerator() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (context) => const StyleGeneratorScreen()),
    );
  }

  /// Shows the QR code dialog for mobile control.
  void _showQrCodeDialog(LocalizationProvider localization) {
    final webServer = context.read<WebServerService?>();
    if (webServer == null) {
      AppSnackbar.show(
        context,
        text: localization.tr('error'),
        type: NesSnackbarType.error,
      );
      return;
    }

    final dashboardUrl = webServer.getDashboardUrl();

    showDialog(
      context: context,
      builder: (context) => Dialog(
        child: AppPanel(
          label: localization.tr('qr_code_title'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // QR Code
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: QrImageView(
                    data: dashboardUrl,
                    version: QrVersions.auto,
                    size: 200,
                    backgroundColor: Colors.white,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                  ),
                ),
                const SizedBox(height: 16),

                // Description
                Text(
                  localization.tr('qr_code_description'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 8),

                // Network warning
                Text(
                  localization.tr('same_network_required'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                    color: Colors.grey,
                  ),
                ),
                const SizedBox(height: 16),

                // URL display
                AppPanel(
                  label: localization.tr('dashboard_url'),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: SelectableText(
                      dashboardUrl,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Buttons
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppButton.text(
                      type: NesButtonType.primary,
                      text: localization
                          .tr('link_copied')
                          .replaceAll(' copied', ''),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: dashboardUrl));
                        AppSnackbar.show(
                          context,
                          text: localization.tr('link_copied'),
                          type: NesSnackbarType.success,
                        );
                      },
                    ),
                    const SizedBox(width: 16),
                    AppButton.text(
                      type: NesButtonType.normal,
                      text: localization.tr('close'),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Builds the main timer display.
  Widget _buildTimerDisplay(TimerProvider timer) {
    final classic = context.watch<ThemeProvider>().isClassic;
    final display = Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(
          timer.formatDuration(),
          style: TextStyle(
            fontSize: 64,
            fontWeight: FontWeight.bold,
            fontFamily: classic ? null : 'monospace',
            letterSpacing: classic ? 0 : 4,
          ),
        ),
      ),
    );
    if (classic) return display;
    return AppPanel(
      label: context.read<LocalizationProvider>().tr('timer'),
      child: display,
    );
  }

  /// Builds the main timer control buttons (start/pause, +/- minutes).
  Widget _buildTimerControls(
    TimerProvider timer,
    LocalizationProvider localization,
  ) {
    return AppPanel(
      label: localization.tr('controls'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // -1 minute button
            AppButton.text(
              type: NesButtonType.warning,
              text: '-1 ${localization.tr('min')}',
              onPressed: timer.subtractMinute,
            ),
            const SizedBox(width: 16),

            // Start/Pause button
            AppButton.text(
              type: timer.isRunning
                  ? NesButtonType.warning
                  : NesButtonType.success,
              text: timer.isRunning
                  ? localization.tr('pause')
                  : localization.tr('start'),
              onPressed: timer.toggle,
            ),
            const SizedBox(width: 16),

            // +1 minute button
            AppButton.text(
              type: NesButtonType.primary,
              text: '+1 ${localization.tr('min')}',
              onPressed: timer.addMinute,
            ),
          ],
        ),
      ),
    );
  }

  /// Builds quick time adjustment buttons.
  Widget _buildQuickTimeButtons(
    TimerProvider timer,
    LocalizationProvider localization,
  ) {
    return AppPanel(
      label: localization.tr('quick_time'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            AppButton.text(
              type: NesButtonType.normal,
              text: '+5 ${localization.tr('min')}',
              onPressed: () => timer.addMinutes(5),
            ),
            AppButton.text(
              type: NesButtonType.normal,
              text: '+10 ${localization.tr('min')}',
              onPressed: () => timer.addMinutes(10),
            ),
            AppButton.text(
              type: NesButtonType.normal,
              text: '+30 ${localization.tr('min')}',
              onPressed: () => timer.addMinutes(30),
            ),
            AppButton.text(
              type: NesButtonType.normal,
              text: '+1 ${localization.tr('hour')}',
              onPressed: () => timer.addMinutes(60),
            ),
            AppButton.text(
              type: NesButtonType.error,
              text: localization.tr('reset'),
              onPressed: () => _confirmReset(timer, localization),
            ),
          ],
        ),
      ),
    );
  }

  /// Builds the set time section with input fields.
  Widget _buildSetTimeSection(
    TimerProvider timer,
    LocalizationProvider localization,
  ) {
    return AppPanel(
      label: localization.tr('set_time'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // Time input fields
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildTimeInput(
                  controller: _hoursController,
                  label: localization.tr('hours'),
                  maxValue: 99,
                ),
                const SizedBox(width: 8),
                const Text(':', style: TextStyle(fontSize: 24)),
                const SizedBox(width: 8),
                _buildTimeInput(
                  controller: _minutesController,
                  label: localization.tr('minutes'),
                  maxValue: 59,
                ),
                const SizedBox(width: 8),
                const Text(':', style: TextStyle(fontSize: 24)),
                const SizedBox(width: 8),
                _buildTimeInput(
                  controller: _secondsController,
                  label: localization.tr('seconds'),
                  maxValue: 59,
                ),
              ],
            ),
            const SizedBox(height: 16),
            AppButton.text(
              type: NesButtonType.primary,
              text: localization.tr('set_timer'),
              onPressed: () => _setTimerFromInputs(timer),
            ),
            const SizedBox(height: 16),
            // Add minutes input
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: _addMinutesController,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    decoration: InputDecoration(
                      hintText: localization.tr('min'),
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AppButton.text(
                  type: NesButtonType.success,
                  text: '+${localization.tr('add')}',
                  onPressed: () => _addMinutesFromInput(timer),
                ),
                const SizedBox(width: 8),
                AppButton.text(
                  type: NesButtonType.warning,
                  text: '-${localization.tr('subtract')}',
                  onPressed: () => _subtractMinutesFromInput(timer),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Builds a time input field.
  Widget _buildTimeInput({
    required TextEditingController controller,
    required String label,
    required int maxValue,
  }) {
    return Column(
      children: [
        SizedBox(
          width: 60,
          child: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            decoration: InputDecoration(
              hintText: '00',
              border: const OutlineInputBorder(),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 8,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }

  /// Sets the timer from input fields.
  void _setTimerFromInputs(TimerProvider timer) {
    final hours = int.tryParse(_hoursController.text) ?? 0;
    final minutes = int.tryParse(_minutesController.text) ?? 0;
    final seconds = int.tryParse(_secondsController.text) ?? 0;

    timer.setTime(hours, minutes, seconds);

    // Clear inputs
    _hoursController.clear();
    _minutesController.clear();
    _secondsController.clear();

    AppSnackbar.show(
      context,
      text: 'Timer set!',
      type: NesSnackbarType.success,
    );
  }

  /// Adds minutes from input field.
  void _addMinutesFromInput(TimerProvider timer) {
    final minutes = int.tryParse(_addMinutesController.text) ?? 0;
    if (minutes > 0) {
      timer.addMinutes(minutes);
      _addMinutesController.clear();
      AppSnackbar.show(
        context,
        text: '+$minutes min',
        type: NesSnackbarType.success,
      );
    }
  }

  /// Subtracts minutes from input field.
  void _subtractMinutesFromInput(TimerProvider timer) {
    final minutes = int.tryParse(_addMinutesController.text) ?? 0;
    if (minutes > 0) {
      timer.addMinutes(-minutes);
      _addMinutesController.clear();
      AppSnackbar.show(
        context,
        text: '-$minutes min',
        type: NesSnackbarType.warning,
      );
    }
  }

  /// Shows confirmation dialog before resetting timer.
  Future<void> _confirmReset(
    TimerProvider timer,
    LocalizationProvider localization,
  ) async {
    final result = await AppConfirmDialog.show(
      context: context,
      message: localization.tr('reset_confirm'),
      confirmLabel: localization.tr('reset'),
      cancelLabel: localization.tr('cancel'),
    );

    if (result == true && mounted) {
      timer.reset();
      AppSnackbar.show(
        context,
        text: localization.tr('timer_reset'),
        type: NesSnackbarType.normal,
      );
    }
  }

  /// Builds the statistics section with recent donations and top donators.
  Widget _buildStatisticsSection(
    DonationService donationService,
    LocalizationProvider localization,
  ) {
    final stats = donationService.statistics;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Recent donations
        Expanded(
          child: AppPanel(
            label: localization.tr('recent_donations'),
            child: SizedBox(
              height: 200,
              child: stats.recentDonations.isEmpty
                  ? Center(
                      child: Text(
                        localization.tr('no_donations'),
                        style: const TextStyle(
                          fontStyle: FontStyle.italic,
                          color: Colors.grey,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: stats.recentDonations.take(10).length,
                      itemBuilder: (context, index) {
                        final donation = stats.recentDonations[index];
                        return _buildDonationItem(donation);
                      },
                    ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        // Top donators
        Expanded(
          child: AppPanel(
            label: localization.tr('top_donators'),
            child: SizedBox(
              height: 200,
              child: stats.topDonators.isEmpty
                  ? Center(
                      child: Text(
                        localization.tr('no_donators'),
                        style: const TextStyle(
                          fontStyle: FontStyle.italic,
                          color: Colors.grey,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: stats.getSortedTopDonators(limit: 10).length,
                      itemBuilder: (context, index) {
                        final entry = stats.getSortedTopDonators(
                          limit: 10,
                        )[index];
                        return _buildTopDonatorItem(
                          index + 1,
                          entry.key,
                          entry.value,
                        );
                      },
                    ),
            ),
          ),
        ),
      ],
    );
  }

  /// Builds a single donation item in the list.
  Widget _buildDonationItem(DonationRecord donation) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              donation.username,
              style: const TextStyle(fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            '+${donation.minutesAdded} min',
            style: const TextStyle(color: Colors.green),
          ),
        ],
      ),
    );
  }

  /// Builds a single top donator item in the list.
  Widget _buildTopDonatorItem(int rank, String username, int totalMinutes) {
    Color rankColor;
    switch (rank) {
      case 1:
        rankColor = Colors.amber;
        break;
      case 2:
        rankColor = Colors.grey;
        break;
      case 3:
        rankColor = Colors.brown;
        break;
      default:
        rankColor = Colors.blueGrey;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: rankColor,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '$rank',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(username, overflow: TextOverflow.ellipsis)),
          Text(
            '$totalMinutes min',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}
