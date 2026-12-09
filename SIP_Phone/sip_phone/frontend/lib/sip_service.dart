import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sip_ua/sip_ua.dart';

enum SipRegistrationState { unregistered, registering, registered, failed }

class ActiveCall {
  ActiveCall({
    required this.call,
    required this.remoteIdentity,
    this.isOnHold = false,
    this.isRemoteHeld = false,
    this.isMuted = false,
    this.isIncoming = false,
  });

  final Call call;
  final String remoteIdentity;
  bool isOnHold;
  bool isRemoteHeld;
  bool isMuted;
  final bool isIncoming;
}

class SipRegistrationException implements Exception {
  const SipRegistrationException(this.message);

  final String message;

  @override
  String toString() => message;
}

class MicrophonePermissionException implements Exception {
  const MicrophonePermissionException();

  @override
  String toString() => 'Microphone access is required to make or answer calls.';
}

class SipService extends ChangeNotifier implements SipUaHelperListener {
  SipService._() {
    _helper.addSipUaHelperListener(this);
    if (WebRTC.platformIsWindows) {
      navigator.mediaDevices.ondevicechange = (_) {
        if (_activeCall != null) {
          _routeActiveCallAudio();
        }
      };
    }
  }

  static final SipService _instance = SipService._();

  factory SipService() => _instance;

  static const String _webSocketUrl = 'wss://125whitelable.balatrix.com:7443';
  static const String _sipDomain = '125whitelable.balatrix.com';
  static const Duration _registrationTimeout = Duration(seconds: 15);

  final SIPUAHelper _helper = SIPUAHelper();
  Completer<void>? _registrationCompleter;

  SipRegistrationState _registrationState = SipRegistrationState.unregistered;
  SipRegistrationState get registrationState => _registrationState;

  ActiveCall? _activeCall;
  ActiveCall? get activeCall => _activeCall;

  String? _extension;
  String? get extension => _extension;

  bool get isRegistered =>
      _registrationState == SipRegistrationState.registered;

  Future<void> initAndLogin({
    required String username,
    required String password,
  }) async {
    final extension = username.trim();
    if (extension.isEmpty || password.isEmpty) {
      throw const SipRegistrationException(
        'Enter both an extension and SIP password.',
      );
    }

    if (_registrationCompleter != null) {
      throw const SipRegistrationException(
        'A SIP registration attempt is already in progress.',
      );
    }

    _extension = extension;
    _registrationState = SipRegistrationState.registering;
    notifyListeners();

    final registrationCompleter = Completer<void>();
    _registrationCompleter = registrationCompleter;

    final settings = UaSettings()
      ..transportType = TransportType.WS
      ..webSocketUrl = _webSocketUrl
      ..webSocketSettings = WebSocketSettings()
      ..uri = 'sip:$extension@$_sipDomain'
      ..authorizationUser = extension
      ..password = password
      ..displayName = extension
      ..userAgent = 'Balatrix-Flutter-Softphone/1.0'
      ..dtmfMode = DtmfMode.RFC2833
      ..register = true;

    try {
      await Future.wait<void>([
        _helper.start(settings),
        registrationCompleter.future.timeout(_registrationTimeout),
      ], eagerError: true);
    } on TimeoutException {
      _registrationState = SipRegistrationState.failed;
      _helper.stop();
      notifyListeners();
      throw const SipRegistrationException(
        'SIP registration timed out. Check your network and try again.',
      );
    } catch (_) {
      _registrationState = SipRegistrationState.failed;
      notifyListeners();
      rethrow;
    } finally {
      if (identical(_registrationCompleter, registrationCompleter)) {
        _registrationCompleter = null;
      }
    }
  }

  Future<void> unregister() async {
    final call = _activeCall?.call;
    if (call != null) call.hangup();

    _helper.stop();
    _extension = null;
    _activeCall = null;
    _registrationState = SipRegistrationState.unregistered;
    notifyListeners();
  }

  Future<void> makeCall(String destination) async {
    if (!isRegistered) {
      throw const SipRegistrationException('Register before placing a call.');
    }
    if (destination.trim().isEmpty) {
      throw const SipRegistrationException('Enter a number to call.');
    }
    await _requestMicrophonePermission();

    final number = destination.trim();
    final target = number.contains('@') ? number : 'sip:$number@$_sipDomain';
    final started = await _helper.call(target, voiceOnly: true);
    if (!started) {
      throw const SipRegistrationException(
        'The SIP connection is unavailable. Try registering again.',
      );
    }
  }

  Future<void> answerCall() async {
    final call = _activeCall?.call;
    if (call == null || !_activeCall!.isIncoming) {
      throw const SipRegistrationException(
        'There is no incoming call to answer.',
      );
    }
    await _requestMicrophonePermission();
    call.answer(_helper.buildCallOptions(true));
  }

  Future<void> setSpeakerOutput(bool enabled) async {
    if (WebRTC.platformIsWindows) {
      await _routeWindowsAudioOutput(preferSpeaker: enabled);
    } else if (WebRTC.platformIsAndroid || WebRTC.platformIsIOS) {
      await Helper.setSpeakerphoneOn(enabled);
    }
  }

  Future<void> _routeCallAudio() async {
    if (WebRTC.platformIsAndroid) {
      await Helper.setSpeakerphoneOnButPreferBluetooth();
    } else if (WebRTC.platformIsWindows) {
      await _routeWindowsAudioOutput();
    }
  }

  Future<void> _routeWindowsAudioOutput({bool preferSpeaker = false}) async {
    final outputs = await Helper.audiooutputs;
    if (outputs.isEmpty) {
      throw const SipRegistrationException(
        'No audio output devices are available. Check Windows sound settings.',
      );
    }

    var selectedOutput = outputs.first;
    if (preferSpeaker) {
      for (final output in outputs) {
        if (output.label.toLowerCase().contains('speaker')) {
          selectedOutput = output;
          break;
        }
      }
    }
    await Helper.selectAudioOutput(selectedOutput.deviceId);
  }

  void _routeActiveCallAudio() {
    unawaited(
      _routeCallAudio().catchError((Object error, StackTrace stackTrace) {
        debugPrint('Could not route call audio: $error');
        debugPrintStack(stackTrace: stackTrace);
      }),
    );
  }

  void hangupOrReject() {
    _activeCall?.call.hangup({'status_code': 603});
  }

  void toggleMute(bool muted) {
    final activeCall = _activeCall;
    if (activeCall == null || activeCall.isMuted == muted) return;

    if (muted) {
      activeCall.call.mute(true, false);
    } else {
      activeCall.call.unmute(true, false);
    }
    activeCall.isMuted = muted;
    notifyListeners();
  }

  void toggleHold() {
    final activeCall = _activeCall;
    if (activeCall == null) return;
    if (activeCall.isRemoteHeld) return;
    if (activeCall.isOnHold) {
      activeCall.call.unhold();
    } else {
      activeCall.call.hold();
    }
  }

  void sendDtmf(String digit) {
    _activeCall?.call.sendDTMF(digit);
  }

  Future<void> _requestMicrophonePermission() async {
    final status = await Permission.microphone.request();
    if (!status.isGranted) throw const MicrophonePermissionException();
  }

  @override
  void registrationStateChanged(RegistrationState state) {
    debugPrint('SIP registration state: ${state.state}');
    switch (state.state) {
      case RegistrationStateEnum.REGISTERED:
        _registrationState = SipRegistrationState.registered;
        if (!(_registrationCompleter?.isCompleted ?? true)) {
          _registrationCompleter!.complete();
        }
        break;
      case RegistrationStateEnum.REGISTRATION_FAILED:
        _registrationState = SipRegistrationState.failed;
        if (!(_registrationCompleter?.isCompleted ?? true)) {
          _registrationCompleter!.completeError(
            const SipRegistrationException('Invalid extension or password.'),
          );
        }
        break;
      case RegistrationStateEnum.UNREGISTERED:
        _registrationState = _extension == null
            ? SipRegistrationState.unregistered
            : SipRegistrationState.failed;
        break;
      case RegistrationStateEnum.NONE:
        _registrationState = SipRegistrationState.registering;
        break;
      case null:
        break;
    }
    notifyListeners();
  }

  @override
  void callStateChanged(Call call, CallState state) {
    final isCurrentCall =
        _activeCall == null ||
        _activeCall!.call.id == call.id ||
        identical(_activeCall!.call, call);

    if (!isCurrentCall) return;

    switch (state.state) {
      case CallStateEnum.CALL_INITIATION:
      case CallStateEnum.PROGRESS:
      case CallStateEnum.CONNECTING:
      case CallStateEnum.ACCEPTED:
      case CallStateEnum.CONFIRMED:
        _activeCall ??= ActiveCall(
          call: call,
          remoteIdentity: _cleanIdentity(call.remote_identity ?? ''),
          isIncoming: call.direction?.name.toUpperCase() == 'INCOMING',
        );
        if (state.state == CallStateEnum.CONFIRMED) {
          _routeActiveCallAudio();
        }
        break;
      case CallStateEnum.HOLD:
        if (_activeCall != null) {
          final remote =
              state.originator?.toString().contains('remote') ?? false;
          _activeCall!.isRemoteHeld = remote;
          _activeCall!.isOnHold = !remote;
        }
        break;
      case CallStateEnum.UNHOLD:
        if (_activeCall != null) {
          final remote =
              state.originator?.toString().contains('remote') ?? false;
          if (remote) {
            _activeCall!.isRemoteHeld = false;
          } else {
            _activeCall!.isOnHold = false;
          }
        }
        break;
      case CallStateEnum.MUTED:
        if (_activeCall != null) _activeCall!.isMuted = true;
        break;
      case CallStateEnum.UNMUTED:
        if (_activeCall != null) _activeCall!.isMuted = false;
        break;
      case CallStateEnum.ENDED:
      case CallStateEnum.FAILED:
        _activeCall = null;
        break;
      default:
        break;
    }
    notifyListeners();
  }

  @override
  void onNewMessage(SIPMessageRequest msg) {}

  @override
  void onNewNotify(Notify ntf) {}

  @override
  void onNewReinvite(ReInvite event) {}

  @override
  void transportStateChanged(TransportState state) {
    switch (state.state) {
      case TransportStateEnum.CONNECTING:
      case TransportStateEnum.CONNECTED:
        if (_registrationState != SipRegistrationState.registered) {
          _registrationState = SipRegistrationState.registering;
        }
        break;
      case TransportStateEnum.DISCONNECTED:
        _registrationState = _extension == null
            ? SipRegistrationState.unregistered
            : SipRegistrationState.failed;
        if (!(_registrationCompleter?.isCompleted ?? true)) {
          _registrationCompleter!.completeError(
            const SipRegistrationException(
              'Could not connect to the SIP server.',
            ),
          );
        }
        break;
      case TransportStateEnum.NONE:
        break;
    }
    notifyListeners();
  }

  String _cleanIdentity(String raw) => raw
      .replaceAll(RegExp(r'sip:', caseSensitive: false), '')
      .split('@')
      .first
      .replaceAll(RegExp(r'[<>]'), '')
      .trim();
}
