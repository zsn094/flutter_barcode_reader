import 'package:barcode_scan/barcode_scan.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  runApp(const _MyApp());
}

class _MyApp extends StatefulWidget {
  const _MyApp();

  @override
  _MyAppState createState() => _MyAppState();
}

class _MyAppState extends State<_MyApp> {
  ScanResult? scanResult;

  var _numberOfCameras = 0;
  var _autoEnableFlash = false;

  static final _possibleFormats = BarcodeFormat.values.toList()
    ..removeWhere((e) => e == BarcodeFormat.unknown);

  List<BarcodeFormat> selectedFormats = [..._possibleFormats];

  @override
  void initState() {
    super.initState();

    Future.delayed(Duration.zero, () async {
      try {
        _numberOfCameras = await BarcodeScanner.numberOfCameras;
      } catch (_) {
        _numberOfCameras = 0;
      }
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        appBar: AppBar(
          title: const Text('Barcode Scanner Example'),
          actions: <Widget>[
            IconButton(
              icon: const Icon(Icons.camera),
              tooltip: "Scan",
              onPressed: scan,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: _buildContent(),
        ),
      ),
    );
  }

  List<Widget> _buildContent() {
    final content = <Widget>[
      if (scanResult != null)
        Card(
          child: Column(
            children: <Widget>[
              ListTile(
                title: const Text("Result Type"),
                subtitle: Text(scanResult!.type.toString()),
              ),
              ListTile(
                title: const Text("Raw Content"),
                subtitle: Text(scanResult!.rawContent),
              ),
              ListTile(
                title: const Text("Format"),
                subtitle: Text(scanResult!.format.toString()),
              ),
              ListTile(
                title: const Text("Format note"),
                subtitle: Text(scanResult!.formatNote),
              ),
            ],
          ),
        ),
      const Divider(),
      const ListTile(
        title: Text('Other options'),
        dense: true,
        enabled: false,
      ),
      CheckboxListTile(
        title: const Text("Start with flash"),
        subtitle: const Text("Ignored on HarmonyOS (default scan page controls flash)"),
        value: _autoEnableFlash,
        onChanged: (checked) {
          setState(() {
            _autoEnableFlash = checked ?? false;
          });
        },
      ),
      ListTile(
        title: Text('Number of cameras: $_numberOfCameras'),
        subtitle: const Text('Camera selection is not exposed by the HarmonyOS default scan page'),
      ),
      const Divider(),
      const ListTile(
        title: Text('Barcode formats'),
        dense: true,
        enabled: false,
      ),
    ];

    content.addAll(_possibleFormats.map(
      (format) => CheckboxListTile(
        value: selectedFormats.contains(format),
        onChanged: (checked) {
          setState(() {
            if (checked == true) {
              selectedFormats.add(format);
            } else {
              selectedFormats.remove(format);
            }
          });
        },
        title: Text(format.toString()),
      ),
    ));

    return content;
  }

  Future<void> scan() async {
    try {
      final options = ScanOptions(
        restrictFormat: selectedFormats,
        autoEnableFlash: _autoEnableFlash,
        android: const AndroidOptions(),
      );

      final result = await BarcodeScanner.scan(options: options);

      if (!mounted) return;
      setState(() => scanResult = result);
    } on PlatformException catch (e) {
      final result = ScanResult(
        type: ResultType.Error,
        format: BarcodeFormat.unknown,
      );

      if (e.code == BarcodeScanner.cameraAccessDenied) {
        result.rawContent = 'The user did not grant the camera permission!';
      } else {
        result.rawContent = 'Unknown error: $e';
      }
      if (!mounted) return;
      setState(() => scanResult = result);
    }
  }
}
