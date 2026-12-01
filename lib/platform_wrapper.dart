import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import './model/model.dart';
import 'gen/protos/protos.pb.dart' as proto;

// ignore: avoid_classes_with_only_static_members
/// Barcode scanner plugin
/// Simply call `var barcode = await BarcodeScanner.scan()` to scan a barcode
class BarcodeScanner {
  /// If the user has granted the access to the camera this code is returned.
  static const cameraAccessGranted = 'PERMISSION_GRANTED';

  /// If the user has not granted the access to the camera this code is thrown.
  static const cameraAccessDenied = 'PERMISSION_NOT_GRANTED';

  /// The method channel
  static const MethodChannel _channel =
      MethodChannel('de.mintware.barcode_scan');

  /// The event channel
  static const EventChannel _eventChannel =
      EventChannel('de.mintware.barcode_scan/events');

  /// Starts the camera for scanning the barcode, shows a preview window and
  /// returns the barcode if one was scanned.
  /// Can throw an exception.
  /// See also [cameraAccessDenied]
  static Future<ScanResult> scan({
    ScanOptions options = const ScanOptions(),
  }) async {
    assert(options != null);
    if (Platform.isIOS || Platform.isOhos) {
      return _doScan(options);
    }

    var events = _eventChannel.receiveBroadcastStream();
    var completer = Completer<ScanResult>();

    late StreamSubscription subscription;
    subscription = events.listen((event) async {
      if (event is String) {
        if (event == cameraAccessGranted) {
          subscription.cancel();
          completer.complete(await _doScan(options));
        } else if (event == cameraAccessDenied) {
          subscription.cancel();
          completer.completeError(PlatformException(code: event));
        }
      }
    });

    var permissionsRequested =
        await _channel.invokeMethod('requestCameraPermission');

    if (permissionsRequested) {
      return completer.future;
    } else {
      subscription.cancel();
      return _doScan(options);
    }
  }

  static Future<ScanResult> _doScan(ScanOptions options) async {
    if (Platform.isOhos) {
      return _doScanOhos(options);
    }
    var config = proto.Configuration()
      ..useCamera = options.useCamera
      ..restrictFormat.addAll(options.restrictFormat)
      ..autoEnableFlash = options.autoEnableFlash
      ..strings.addAll(options.strings)
      ..android = (proto.AndroidConfiguration()
            ..useAutoFocus = options.android.useAutoFocus
            ..aspectTolerance = options.android.aspectTolerance
          /**/)
    /**/;
    var buffer = await _channel.invokeMethod('scan', config.writeToBuffer());
    var tmpResult = proto.ScanResult.fromBuffer(buffer);
    return ScanResult(
      format: tmpResult.format,
      formatNote: tmpResult.formatNote,
      rawContent: tmpResult.rawContent,
      type: tmpResult.type,
    );
  }

  static Future<ScanResult> _doScanOhos(ScanOptions options) async {
    // On OHOS there is no native protobuf runtime, so the channel contract uses
    // structured data (Map) instead of protobuf binary. See
    // `ohos/.../BarcodeScanPlugin.ets` for the encoded/decoded field names and
    // the enum value convention (values match the protobuf enum ordinals).
    final config = <String, dynamic>{
      'restrictFormat': options.restrictFormat.map((e) => e.value).toList(),
      'useCamera': options.useCamera,
      'autoEnableFlash': options.autoEnableFlash,
      'strings': options.strings,
    };

    final dynamic data = await _channel.invokeMethod('scan', config);

    if (data is! Map) {
      return ScanResult(
        type: proto.ResultType.Error,
        rawContent: 'No data was scanned',
        format: proto.BarcodeFormat.unknown,
        formatNote: '',
      );
    }

    final type = proto.ResultType.valueOf(
      (data['type'] as num?)?.toInt() ?? proto.ResultType.Error.value,
    );
    final format = proto.BarcodeFormat.valueOf(
      (data['format'] as num?)?.toInt() ?? proto.BarcodeFormat.unknown.value,
    );

    return ScanResult(
      type: type,
      rawContent: (data['rawContent'] as String?) ?? '',
      format: format,
      formatNote: (data['formatNote'] as String?) ?? '',
    );
  }

  /// Returns the number of cameras which are available
  /// Use n-1 as the index of the camera which should be used.
  static Future<int> get numberOfCameras async {
    final result = await _channel.invokeMethod<int>('numberOfCameras');
    return result ?? 0;
  }
}
