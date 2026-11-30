import {
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
  EventChannel,
  EventSink,
  StreamHandler,
  AbilityAware,
  AbilityPluginBinding,
} from '@ohos/flutter_ohos';
import { common } from '@kit.AbilityKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { camera } from '@kit.CameraKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const METHOD_CHANNEL_NAME: string = 'de.mintware.barcode_scan';
const EVENT_CHANNEL_NAME: string = 'de.mintware.barcode_scan/events';

const LOG_DOMAIN: number = 0xFF02;
const LOG_TAG: string = 'BarcodeScanPlugin';

// ResultType protobuf ordinals — must match lib/gen/protos/protos.pbenum.dart.
const RESULT_TYPE_BARCODE: number = 0;
const RESULT_TYPE_CANCELLED: number = 1;
const RESULT_TYPE_ERROR: number = 2;

// BarcodeFormat protobuf ordinals — must match lib/gen/protos/protos.pbenum.dart.
const FORMAT_UNKNOWN: number = 0;
const FORMAT_AZTEC: number = 1;
const FORMAT_CODE39: number = 2;
const FORMAT_CODE93: number = 3;
const FORMAT_EAN8: number = 4;
const FORMAT_EAN13: number = 5;
const FORMAT_CODE128: number = 6;
const FORMAT_DATA_MATRIX: number = 7;
const FORMAT_QR: number = 8;
const FORMAT_INTERLEAVED_2_OF_5: number = 9;
const FORMAT_UPCE: number = 10;
const FORMAT_PDF417: number = 11;

// Scan Kit error code: the user canceled the system scan page (API 12+).
const ERR_SCAN_CANCELLED: number = 1000500002;

/**
 * barcode_scan 插件鸿蒙端实现。
 *
 * 采用 Scan Kit 默认扫码（scanBarcode.startScanForResult）兑现扫码主流程：
 * 系统扫码页内部处理相机权限，App 无需声明/申请 ohos.permission.CAMERA。
 *
 * MethodChannel: de.mintware.barcode_scan
 *   - scan(Map)                -> Map{type, rawContent, format, formatNote}
 *   - numberOfCameras()        -> int
 *   - requestCameraPermission() -> bool（默认扫码恒为 false，等同 iOS no-op）
 * EventChannel: de.mintware.barcode_scan/events
 *   - 默认扫码无 App 相机权限流程，EventChannel 仅做占位，不主动推送事件。
 *
 * 跨端契约使用结构化 Map 编码（ArkTS 无原生 protobuf 运行时），枚举值沿用
 * protobuf 枚举序号，Dart 侧通过 Platform.isOhos 分支切换到同一编码。
 */
export default class BarcodeScanPlugin implements FlutterPlugin, MethodCallHandler, StreamHandler, AbilityAware {
  private methodChannel: MethodChannel | null = null;
  private eventChannel: EventChannel | null = null;
  private eventSink: EventSink | null = null;
  private context: common.UIAbilityContext | null = null;

  getUniqueClassName(): string {
    return 'BarcodeScanPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.methodChannel = new MethodChannel(binding.getBinaryMessenger(), METHOD_CHANNEL_NAME);
    this.methodChannel.setMethodCallHandler(this);

    this.eventChannel = new EventChannel(binding.getBinaryMessenger(), EVENT_CHANNEL_NAME);
    this.eventChannel.setStreamHandler(this);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    if (this.methodChannel !== null) {
      this.methodChannel.setMethodCallHandler(null);
      this.methodChannel = null;
    }
    // EventChannel.setStreamHandler 不接受 null，引擎卸载时由 messenger 一并清理。
    this.eventChannel = null;
    this.eventSink = null;
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    const ability = binding.getAbility();
    if (ability !== null && ability !== undefined) {
      this.context = ability.context as common.UIAbilityContext;
    }
  }

  onDetachedFromAbility(): void {
    this.context = null;
  }

  onListen(args: Object, events: EventSink): void {
    // 默认扫码无 App 相机权限流程，无需向 Dart 推送权限事件；仅保存 sink 备用。
    this.eventSink = events;
  }

  onCancel(args: Object): void {
    this.eventSink = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'scan':
        this.handleScan(call, result);
        break;
      case 'numberOfCameras':
        this.handleNumberOfCameras(result);
        break;
      case 'requestCameraPermission':
        // 默认扫码由系统扫码页内部处理相机权限，等同 iOS 的 no-op。
        result.success(false);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  private async handleScan(call: MethodCall, result: MethodResult): Promise<void> {
    if (!scanCore.isDefaultScanSupported()) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Default scan is not supported on this device');
      result.success(this.buildResultMap(RESULT_TYPE_ERROR, 'Default scan is not supported on this device', FORMAT_UNKNOWN, ''));
      return;
    }

    if (this.context === null) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'UIAbility context is not available');
      result.success(this.buildResultMap(RESULT_TYPE_ERROR, 'UIAbility context is not available', FORMAT_UNKNOWN, ''));
      return;
    }

    const args = call.args as Map<string, Object> | null;
    let restrictFormat: number[] = [];
    if (args !== null && args !== undefined) {
      const restrictRaw = args.get('restrictFormat') as Object;
      restrictFormat = (restrictRaw as number[]) ?? [];
    }

    const options: scanBarcode.ScanOptions = {
      scanTypes: this.mapRestrictFormats(restrictFormat),
      enableMultiMode: false,
      enableAlbum: true
    };

    try {
      const data: scanBarcode.ScanResult = await scanBarcode.startScanForResult(this.context, options);
      const format: number = this.mapScanTypeToBarcodeFormat(data.scanType);
      result.success(this.buildResultMap(RESULT_TYPE_BARCODE, data.originalValue, format, ''));
    } catch (err) {
      const e = err as BusinessError;
      if (e.code === ERR_SCAN_CANCELLED) {
        result.success(this.buildResultMap(RESULT_TYPE_CANCELLED, '', FORMAT_UNKNOWN, ''));
      } else {
        const message = e.message.length > 0 ? e.message : 'Failed to scan';
        hilog.error(LOG_DOMAIN, LOG_TAG, 'startScanForResult failed, code=%{public}d, message=%{public}s', e.code, e.message);
        result.success(this.buildResultMap(RESULT_TYPE_ERROR, message, FORMAT_UNKNOWN, ''));
      }
    }
  }

  private async handleNumberOfCameras(result: MethodResult): Promise<void> {
    if (this.context === null) {
      result.success(1);
      return;
    }
    try {
      const manager = camera.getCameraManager(this.context);
      const cameras = await manager.getSupportedCameras();
      if (cameras.length === 0) {
        // 默认扫码固定使用默认摄像头，设备无可用相机列表时按单摄处理。
        result.success(1);
      } else {
        result.success(cameras.length);
      }
    } catch (err) {
      // 未授予 CAMERA 权限或相机枚举失败时，默认扫码仍可用（单默认摄像头）。
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Failed to enumerate cameras, fallback to 1');
      result.success(1);
    }
  }

  private buildResultMap(type: number, rawContent: string, format: number, formatNote: string): Map<string, Object> {
    const map = new Map<string, Object>();
    map.set('type', type);
    map.set('rawContent', rawContent);
    map.set('format', format);
    map.set('formatNote', formatNote);
    return map;
  }

  private mapRestrictFormats(formats: number[]): scanCore.ScanType[] {
    const result: scanCore.ScanType[] = [];
    for (const f of formats) {
      const scanType = this.mapBarcodeFormatToScanType(f);
      if (scanType !== null) {
        result.push(scanType);
      }
    }
    if (result.length === 0) {
      result.push(scanCore.ScanType.ALL);
    }
    return result;
  }

  private mapBarcodeFormatToScanType(value: number): scanCore.ScanType | null {
    switch (value) {
      case FORMAT_AZTEC:
        return scanCore.ScanType.AZTEC_CODE;
      case FORMAT_CODE39:
        return scanCore.ScanType.CODE39_CODE;
      case FORMAT_CODE93:
        return scanCore.ScanType.CODE93_CODE;
      case FORMAT_EAN8:
        return scanCore.ScanType.EAN8_CODE;
      case FORMAT_EAN13:
        return scanCore.ScanType.EAN13_CODE;
      case FORMAT_CODE128:
        return scanCore.ScanType.CODE128_CODE;
      case FORMAT_DATA_MATRIX:
        return scanCore.ScanType.DATAMATRIX_CODE;
      case FORMAT_QR:
        return scanCore.ScanType.QR_CODE;
      case FORMAT_INTERLEAVED_2_OF_5:
        // Interleaved 2 of 5 在 OHOS Scan Kit 仅提供 ITF14_CODE（ITF-14 限定 14 位变体），非严格 1:1。
        return scanCore.ScanType.ITF14_CODE;
      case FORMAT_UPCE:
        return scanCore.ScanType.UPC_E_CODE;
      case FORMAT_PDF417:
        return scanCore.ScanType.PDF417_CODE;
      default:
        return null;
    }
  }

  private mapScanTypeToBarcodeFormat(scanType: scanCore.ScanType): number {
    switch (scanType) {
      case scanCore.ScanType.AZTEC_CODE:
        return FORMAT_AZTEC;
      case scanCore.ScanType.CODE39_CODE:
        return FORMAT_CODE39;
      case scanCore.ScanType.CODE93_CODE:
        return FORMAT_CODE93;
      case scanCore.ScanType.EAN8_CODE:
        return FORMAT_EAN8;
      case scanCore.ScanType.EAN13_CODE:
        return FORMAT_EAN13;
      case scanCore.ScanType.CODE128_CODE:
        return FORMAT_CODE128;
      case scanCore.ScanType.DATAMATRIX_CODE:
        return FORMAT_DATA_MATRIX;
      case scanCore.ScanType.QR_CODE:
        return FORMAT_QR;
      case scanCore.ScanType.ITF14_CODE:
        return FORMAT_INTERLEAVED_2_OF_5;
      case scanCore.ScanType.UPC_E_CODE:
        return FORMAT_UPCE;
      case scanCore.ScanType.PDF417_CODE:
        return FORMAT_PDF417;
      default:
        return FORMAT_UNKNOWN;
    }
  }
}