import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';

/// Crops a recognized dish out of the shared meal photo.
///
/// Vision models are asked for a normalized bounding box per dish. When the
/// box is missing or the crop fails, the item is returned unchanged and the
/// log row falls back to the full photo or the meal icon.
class PhotoCropService {
  PhotoCropService({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const _maxOutputSide = 512;

  /// Longest edge for persisted full-meal originals (matches picker output).
  static const _maxMealSide = 1024;

  final DateTime Function() _clock;

  /// Persists a full photo into `<appSupport>/meal_photos/` so history entries
  /// and training exports do not lose originals when the OS clears the
  /// `image_picker` temporary cache.
  ///
  /// Returns the persisted path, or `null` when [sourcePath] is null, missing
  /// or copying fails (the caller then keeps its previous fallback behavior).
  Future<String?> persistOriginalPhoto(String? sourcePath) async {
    if (sourcePath == null || sourcePath.trim().isEmpty) return null;
    final source = File(sourcePath);
    if (!await source.exists()) return null;

    Directory dir;
    try {
      final support = await getApplicationSupportDirectory();
      dir = Directory('${support.path}/meal_photos');
      await dir.create(recursive: true);
    } catch (e) {
      debugPrint('meal photo directory unavailable: $e');
      return null;
    }

    // Already inside meal_photos (e.g. retry or re-save): reuse in place.
    if (source.parent.path == dir.path) return source.path;

    final id =
        '${_clock().microsecondsSinceEpoch}_${const Uuid().v4().substring(0, 8)}';
    final target = File('${dir.path}/meal_$id.jpg');
    try {
      final bytes = await source.readAsBytes();
      if (bytes.isEmpty) return null;
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      codec.dispose();
      try {
        final longest = math.max(image.width, image.height);
        // Picker photos are already ≤1024 JPEG; avoid re-encoding when small.
        if (longest <= _maxMealSide && _looksLikeJpeg(bytes)) {
          await target.writeAsBytes(bytes, flush: true);
          return target.path;
        }
        final scale = math.min(1.0, _maxMealSide / longest);
        final outW = math.max(1, (image.width * scale).round());
        final outH = math.max(1, (image.height * scale).round());
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawImageRect(
          image,
          ui.Rect.fromLTWH(
            0,
            0,
            image.width.toDouble(),
            image.height.toDouble(),
          ),
          ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
          ui.Paint()..filterQuality = ui.FilterQuality.medium,
        );
        final picture = recorder.endRecording();
        final scaled = await picture.toImage(outW, outH);
        picture.dispose();
        try {
          final data = await scaled.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) return null;
          final pngFile = File('${dir.path}/meal_$id.png');
          await pngFile.writeAsBytes(data.buffer.asUint8List(), flush: true);
          return pngFile.path;
        } finally {
          scaled.dispose();
        }
      } finally {
        image.dispose();
      }
    } catch (e) {
      debugPrint('persist meal photo failed: $e');
      return null;
    }
  }

  static bool _looksLikeJpeg(List<int> bytes) =>
      bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;

  Future<List<AiFoodItem>> attachCrops({
    required String sourcePath,
    required List<AiFoodItem> items,
  }) async {
    final boxed = items.where(
      (item) => item.bbox != null && item.bbox!.length >= 4,
    );
    if (boxed.isEmpty) return items;
    final source = File(sourcePath);
    if (!await source.exists()) return items;

    Directory? outputDir;
    try {
      final support = await getApplicationSupportDirectory();
      outputDir = Directory('${support.path}/dish_photos');
      await outputDir.create(recursive: true);
    } catch (e) {
      debugPrint('dish crop directory unavailable: $e');
      return items;
    }

    final ui.Codec codec;
    final ui.Image image;
    try {
      final bytes = await source.readAsBytes();
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      image = frame.image;
    } catch (e) {
      debugPrint('dish crop decode failed: $e');
      return items;
    }
    try {
      final results = <AiFoodItem>[];
      for (final item in items) {
        final bbox = item.bbox;
        if (bbox == null || bbox.length < 4) {
          results.add(item);
          continue;
        }
        try {
          final path = await _crop(image, bbox, outputDir);
          results.add(path == null ? item : item.copyWith(photoPath: path));
        } catch (e) {
          debugPrint('dish crop failed: $e');
          results.add(item);
        }
      }
      return results;
    } finally {
      image.dispose();
      codec.dispose();
    }
  }

  Future<String?> _crop(
    ui.Image image,
    List<double> bbox,
    Directory outputDir,
  ) async {
    final width = image.width;
    final height = image.height;
    final left = (bbox[0] * width).round().clamp(0, width - 1);
    final top = (bbox[1] * height).round().clamp(0, height - 1);
    final cropWidth = (bbox[2] * width).round().clamp(1, width - left);
    final cropHeight = (bbox[3] * height).round().clamp(1, height - top);
    if (cropWidth < 24 || cropHeight < 24) return null;

    final scale = math.min(
      1.0,
      _maxOutputSide / math.max(cropWidth, cropHeight),
    );
    final outputWidth = math.max(1, (cropWidth * scale).round());
    final outputHeight = math.max(1, (cropHeight * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(
        left.toDouble(),
        top.toDouble(),
        cropWidth.toDouble(),
        cropHeight.toDouble(),
      ),
      ui.Rect.fromLTWH(0, 0, outputWidth.toDouble(), outputHeight.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final cropped = await picture.toImage(outputWidth, outputHeight);
    picture.dispose();
    try {
      final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      final name =
          'dish_${_clock().microsecondsSinceEpoch}_'
          '${const Uuid().v4().substring(0, 8)}.png';
      final file = File('${outputDir.path}/$name');
      await file.writeAsBytes(data.buffer.asUint8List());
      return file.path;
    } finally {
      cropped.dispose();
    }
  }
}
