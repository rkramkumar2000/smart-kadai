import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kadai/voice/phone_speech_service.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';

/// The phone's speech recognition, faked: what the app asked for, and
/// what the phone answers.
class FakePhone extends SpeechToTextPlatform {
  bool allowMic = true;
  bool hasRecognizer = true;
  List<SpeechConfigOption>? options;
  int listens = 0;

  @override
  Future<bool> initialize({
    debugLogging = false,
    List<SpeechConfigOption>? options,
  }) async {
    this.options = options;
    if (!hasRecognizer) {
      throw PlatformException(code: 'recognizerNotAvailable');
    }
    return allowMic;
  }

  @override
  Future<bool> hasPermission() async => allowMic;

  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    listens++;
    return true;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<List<dynamic>> locales() async => ['ta_IN:Tamil (India)'];

  void error(String code) =>
      onError?.call('{"errorMsg":"$code","permanent":false}');
  void status(String s) => onStatus?.call(s);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePhone phone;
  late PhoneSpeechService voice;

  setUp(() {
    // The phone's voice for replies answers at once.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (_) async => 1,
        );
    phone = FakePhone();
    SpeechToTextPlatform.instance = phone;
    voice = PhoneSpeechService(stt: SpeechToText.withMethodChannel());
  });

  test('asks for the mic only, not Bluetooth (Nearby devices)', () async {
    await voice.open();
    expect(voice.isAvailable, isTrue);
    expect(phone.options, contains(SpeechToText.androidNoBluetooth));
  });

  test('mic not allowed: says so and offers the settings button', () async {
    phone.allowMic = false;
    await voice.open();
    expect(voice.isAvailable, isFalse);
    expect(voice.micBlocked, isTrue);
    expect(voice.problem, contains('microphone'));
  });

  test('no speech recognition on the phone: says to update Google', () async {
    phone.hasRecognizer = false;
    await voice.open();
    expect(voice.micBlocked, isFalse);
    expect(voice.problem, contains('Google app'));
  });

  test('phone never starts listening: the owner is told', () {
    fakeAsync((time) {
      voice.start();
      time.flushMicrotasks();
      expect(voice.isListening, isTrue);
      expect(voice.problem, isNull);
      time.elapse(const Duration(seconds: 7));
      expect(voice.problem, contains('not starting'));
      voice.stop();
      time.flushMicrotasks();
    });
  });

  test('repeated errors are shown, and clear once the phone listens', () {
    fakeAsync((time) {
      voice.start();
      time.flushMicrotasks();
      phone.error('error_client');
      phone.error('error_client');
      expect(voice.problem, isNull);
      phone.error('error_client');
      expect(voice.problem, contains('error_client'));
      phone.status('listening');
      expect(voice.problem, isNull);
      // Silence is normal and never shown as a problem.
      for (var i = 0; i < 5; i++) {
        phone.error('error_no_match');
      }
      time.elapse(const Duration(seconds: 7));
      expect(voice.problem, isNull);
      voice.stop();
      time.flushMicrotasks();
    });
  });

  test('a phone that listens normally shows no problem', () {
    fakeAsync((time) {
      voice.start();
      time.flushMicrotasks();
      phone.status('listening');
      time.elapse(const Duration(seconds: 10));
      expect(voice.problem, isNull);
      expect(phone.listens, greaterThan(0));
      voice.stop();
      time.flushMicrotasks();
    });
  });
}
