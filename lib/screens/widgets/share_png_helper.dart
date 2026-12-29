import 'dart:io';
import 'dart:ui' as ui;

import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Captures a [RepaintBoundary] identified by [boundaryKey] into a crisp PNG
/// inside the temporary directory and opens the platform share sheet.
Future<bool> captureAndShareBoundaryPng({
  required GlobalKey boundaryKey,
  required String filePrefix,
  required String subject,
  String errorMessage = 'Could not share card',
  double pixelRatio = 3.0,
}) async {
  try {
    final boundary = boundaryKey.currentContext?.findRenderObject()
        as RenderRepaintBoundary?;
    if (boundary == null) {
      SnackbarService.showMessage('Card preview is not ready yet');
      return false;
    }
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) {
      SnackbarService.showMessage('Could not render PNG image');
      return false;
    }
    final dir = await getTemporaryDirectory();
    final safePrefix = filePrefix.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final file = File(
      '${dir.path}/${safePrefix}_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(byteData.buffer.asUint8List());
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        subject: subject,
      ),
    );
    return true;
  } catch (_) {
    SnackbarService.showMessage(errorMessage);
    return false;
  }
}
