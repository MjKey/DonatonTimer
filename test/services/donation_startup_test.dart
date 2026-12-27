@Tags(['unit'])
library;

import 'dart:async';

import 'package:donaton_timer/main.dart';
import 'package:donaton_timer/models/app_settings.dart';
import 'package:donaton_timer/models/donation.dart';
import 'package:donaton_timer/models/service_config.dart';
import 'package:donaton_timer/models/statistics.dart';
import 'package:donaton_timer/providers/timer_provider.dart';
import 'package:donaton_timer/services/donation_service.dart';
import 'package:donaton_timer/services/donation_service_adapter.dart';
import 'package:donaton_timer/services/log_manager.dart';
import 'package:donaton_timer/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStorageService extends StorageService {
  int? timerDuration;
  AppSettings? settings;
  Statistics? statistics;

  _MemoryStorageService({
    this.timerDuration,
    this.settings,
  });

  @override
  Future<void> init() async {}

  @override
  Future<void> saveTimerDuration(int durationSeconds) async {
    timerDuration = durationSeconds;
  }

  @override
  int? loadTimerDuration() => timerDuration;

  @override
  Future<void> saveSettings(AppSettings settings) async {
    this.settings = settings;
  }

  @override
  AppSettings? loadSettings() => settings;

  @override
  Future<void> saveStatistics(Statistics statistics) async {
    this.statistics = statistics;
  }

  @override
  Statistics? loadStatistics() => statistics;
}

class _FakeStartupAdapter extends BaseDonationServiceAdapter {
  @override
  final String serviceName;
  final Future<void> Function(_FakeStartupAdapter adapter) onConnect;

  _FakeStartupAdapter({
    required this.serviceName,
    required this.onConnect,
  });

  @override
  Future<void> connect(Map<String, dynamic> config) async {
    updateStatus(ConnectionStatus.connecting);
    await onConnect(this);
    updateStatus(ConnectionStatus.connected);
  }

  @override
  Future<void> disconnect() async {
    updateStatus(ConnectionStatus.disconnected);
  }
}

void main() {
  late bool previousLoggingEnabled;

  setUp(() {
    previousLoggingEnabled = LogManager.enabled;
    LogManager.enabled = false;
  });

  tearDown(() {
    LogManager.enabled = previousLoggingEnabled;
  });

  test(
    'donation emitted inside connect() adds time, updates statistics, deduplicates repeat ID, and accepts subsequent donations',
    () async {
      final storage = _MemoryStorageService(
        timerDuration: 3600,
        settings: const AppSettings(
          minutesPerAmount: 600.0,
          timePerAmountMinutes: 60,
          currencyConverterSource: 'none',
          serviceConfigs: {
            'FakeService': ServiceConfig(
              serviceName: 'FakeService',
              enabled: true,
              credentials: {'token': 'test'},
            ),
          },
        ),
      );
      final timerProvider = TimerProvider(storage);
      await timerProvider.init();
      final donationService = DonationService(storage);
      await donationService.init();
      addTearDown(timerProvider.dispose);
      addTearDown(donationService.dispose);

      final startupDonation = Donation(
        id: 'startup-1',
        serviceName: 'FakeService',
        username: 'Viewer',
        amount: 100,
        currency: 'RUB',
        timestamp: DateTime(2026, 1, 1),
      );

      final adapter = _FakeStartupAdapter(
        serviceName: 'FakeService',
        onConnect: (self) async {
          self.emitDonation(startupDonation);
          await Future<void>.delayed(Duration.zero);
        },
      );
      donationService.registerAdapter(adapter);

      await connectEnabledDonationServices(
        donationService: donationService,
        timerProvider: timerProvider,
      );

      expect(timerProvider.duration, 4200);
      expect(donationService.statistics.recentDonations, hasLength(1));
      expect(
        donationService.statistics.recentDonations.first.minutesAdded,
        10,
      );
      expect(donationService.statistics.topDonators['Viewer'], 10);

      // Re-emitting the same ID should still be deduplicated.
      adapter.emitDonation(startupDonation);
      await Future<void>.delayed(Duration.zero);
      expect(timerProvider.duration, 4200);
      expect(donationService.statistics.recentDonations, hasLength(1));

      // A new donation after startup should still add time normally.
      adapter.emitDonation(
        Donation(
          id: 'after-start-2',
          serviceName: 'FakeService',
          username: 'Viewer',
          amount: 100,
          currency: 'RUB',
          timestamp: DateTime(2026, 1, 1, 0, 1),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(timerProvider.duration, 4800);
      expect(donationService.statistics.recentDonations, hasLength(2));
    },
  );

  test(
    'donation emitted by first adapter while second adapter is still connecting adds time immediately',
    () async {
      final storage = _MemoryStorageService(
        timerDuration: 3600,
        settings: const AppSettings(
          minutesPerAmount: 600.0,
          timePerAmountMinutes: 60,
          currencyConverterSource: 'none',
          serviceConfigs: {
            'AdapterA': ServiceConfig(
              serviceName: 'AdapterA',
              enabled: true,
              credentials: {'token': 'a'},
            ),
            'AdapterB': ServiceConfig(
              serviceName: 'AdapterB',
              enabled: true,
              credentials: {'token': 'b'},
            ),
          },
        ),
      );
      final timerProvider = TimerProvider(storage);
      await timerProvider.init();
      final donationService = DonationService(storage);
      await donationService.init();
      addTearDown(timerProvider.dispose);
      addTearDown(donationService.dispose);

      final adapterBStarted = Completer<void>();
      final adapterBFinish = Completer<void>();

      final adapterA = _FakeStartupAdapter(
        serviceName: 'AdapterA',
        onConnect: (_) async {},
      );
      final adapterB = _FakeStartupAdapter(
        serviceName: 'AdapterB',
        onConnect: (_) async {
          adapterBStarted.complete();
          await adapterBFinish.future;
        },
      );
      donationService.registerAdapter(adapterA);
      donationService.registerAdapter(adapterB);

      final startupFuture = connectEnabledDonationServices(
        donationService: donationService,
        timerProvider: timerProvider,
      );

      await adapterBStarted.future;

      adapterA.emitDonation(
        Donation(
          id: 'during-connect-b',
          serviceName: 'AdapterA',
          username: 'EarlyViewer',
          amount: 100,
          currency: 'RUB',
          timestamp: DateTime(2026, 1, 1),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(timerProvider.duration, 4200);

      adapterBFinish.complete();
      await startupFuture;

      expect(timerProvider.duration, 4200);
    },
  );
}
