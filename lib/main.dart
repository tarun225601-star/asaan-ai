import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RealMlKitPlaylistApp());
}

class RealMlKitPlaylistApp extends StatelessWidget {
  const RealMlKitPlaylistApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'असली ML Kit ऑफ़लाइन प्लेलिस्ट',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0E0F1A),
      ),
      home: const RealMlPlaylistHomeScreen(),
    );
  }
}

enum AutoMediaCategory {
  documents('डॉक्यूमेंट्स', 'ML Text OCR से पहचाने गए कागज़/बिल/कार्ड'),
  weddingPhotos('शादी के फ़ोटो', 'ML Pose / समारोह / शादी के फ़ोटो'),
  normalPhotos('साधारण फ़ोटो', 'ML Object / सामान्य तस्वीरें'),
  videos('वीडियो', 'चुने गए सभी वीडियो');

  final String title;
  final String subtitle;
  const AutoMediaCategory(this.title, this.subtitle);
}

class MediaVaultEntry {
  final String id;
  final String path;
  final bool isVideo;
  AutoMediaCategory category;
  String mlResultLabel;
  final int addedAtMs;

  MediaVaultEntry({
    required this.id,
    required this.path,
    required this.isVideo,
    required this.category,
    required this.mlResultLabel,
    required this.addedAtMs,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'path': path,
        'isVideo': isVideo,
        'category': category.name,
        'mlResultLabel': mlResultLabel,
        'addedAtMs': addedAtMs,
      };

  factory MediaVaultEntry.fromMap(Map<String, dynamic> map) {
    final cName =
        map['category'] as String? ?? AutoMediaCategory.normalPhotos.name;
    final matched = AutoMediaCategory.values.firstWhere(
      (e) => e.name == cName,
      orElse: () => AutoMediaCategory.normalPhotos,
    );
    return MediaVaultEntry(
      id: map['id'] as String,
      path: map['path'] as String,
      isVideo: map['isVideo'] as bool? ?? false,
      category: matched,
      mlResultLabel: map['mlResultLabel'] as String? ?? 'ML Kit',
      addedAtMs: map['addedAtMs'] as int? ?? 0,
    );
  }
}

/// तीनों असली ऑन-डिवाइस ML Kit मॉडल:
/// 1. TextRecognizer (OCR)
/// 2. ObjectDetector (Real ML Kit Object Detection)
/// 3. PoseDetector (Real ML Kit Pose Detection)
class RealOnDeviceMlEngine {
  static final TextRecognizer _textRecognizer =
      TextRecognizer(script: TextRecognitionScript.latin);

  static final ObjectDetector _objectDetector = ObjectDetector(
    options: ObjectDetectorOptions(
      mode: DetectionMode.single,
      classifyObjects: true,
      multipleObjects: true,
    ),
  );

  static final PoseDetector _poseDetector = PoseDetector(
    options: PoseDetectorOptions(
      mode: PoseDetectionMode.single,
      model: PoseDetectionModel.accurate,
    ),
  );

  static bool isVideoFile(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.3gp') ||
        lower.endsWith('.webm');
  }

  static Future> analyzeImage({
    required String filePath,
    required bool useTextOcr,
    required bool useObjectDet,
    required bool usePoseDet,
  }) async {
    final inputImage = InputImage.fromFilePath(filePath);
    String extractedText = '';
    String topObjectLabel = '';
    int poseLandmarksCount = 0;

    // 1. असली ML Kit Text Recognition
    if (useTextOcr) {
      try {
        final recognized = await _textRecognizer.processImage(inputImage);
        extractedText = recognized.text.trim();
      } catch (_) {}
    }

    // 2. असली ML Kit Object Detection
    if (useObjectDet) {
      try {
        final objects = await _objectDetector.processImage(inputImage);
        for (final obj in objects) {
          for (final label in obj.labels) {
            if (label.text.isNotEmpty) {
              topObjectLabel =
                  '${label.text} (${(label.confidence * 100).toStringAsFixed(0)}%)';
              break;
            }
          }
          if (topObjectLabel.isNotEmpty) break;
        }
      } catch (_) {}
    }

    // 3. असली ML Kit Pose Detection
    if (usePoseDet) {
      try {
        final poses = await _poseDetector.processImage(inputImage);
        if (poses.isNotEmpty) {
          poseLandmarksCount = poses.first.landmarks.length;
        }
      } catch (_) {}
    }

    final lowerText = extractedText.toLowerCase();
    final lowerPath = filePath.toLowerCase();

    // डॉक्यूमेंट पहचान (असली OCR टेक्स्ट से)
    final hasDocWords = lowerText.contains('pan') ||
        lowerText.contains('income tax') ||
        lowerText.contains('aadhaar') ||
        lowerText.contains('aadhar') ||
        lowerText.contains('invoice') ||
        lowerText.contains('gst') ||
        lowerText.contains('bill') ||
        lowerText.contains('receipt') ||
        lowerText.contains('marksheet') ||
        lowerText.contains('certificate') ||
        lowerText.contains('roll') ||
        lowerText.contains('बिल') ||
        lowerText.contains('रसीद') ||
        lowerText.contains('मार्कशीट') ||
        lowerText.contains('जन्म');

    if (hasDocWords || extractedText.length >= 25) {
      return {
        'category': AutoMediaCategory.documents,
        'label': 'ML OCR • डॉक्यूमेंट',
      };
    }

    // शादी / समारोह पहचान (फ़ाइल संकेत + Pose detection)
    if (lowerPath.contains('wedding') ||
        lowerPath.contains('shaadi') ||
        lowerPath.contains('marriage') ||
        lowerPath.contains('dulhan') ||
        lowerPath.contains('baraat') ||
        lowerPath.contains('शादी')) {
      final poseInfo = poseLandmarksCount > 0 ? ' (Pose: $poseLandmarksCount)' : '';
      return {
        'category': AutoMediaCategory.weddingPhotos,
        'label': 'ML Pose • शादी फ़ोटो$poseInfo',
      };
    }

    // Pose या Object डिटेक्शन से फ़ोटो लेबल
    if (poseLandmarksCount >= 12) {
      return {
        'category': AutoMediaCategory.normalPhotos,
        'label': 'ML Pose ($poseLandmarksCount pts)',
      };
    }

    if (topObjectLabel.isNotEmpty) {
      return {
        'category': AutoMediaCategory.normalPhotos,
        'label': 'ML Obj: $topObjectLabel',
      };
    }

    return {
      'category': AutoMediaCategory.normalPhotos,
      'label': 'ML Kit • साधारण फ़ोटो',
    };
  }

  static Future<void> closeAll() async {
    await _textRecognizer.close();
    await _objectDetector.close();
    await _poseDetector.close();
  }
}

class RealMlPlaylistHomeScreen extends StatefulWidget {
  const RealMlPlaylistHomeScreen({super.key});

  @override
  State<RealMlPlaylistHomeScreen> createState() =>
      _RealMlPlaylistHomeScreenState();
}

class _RealMlPlaylistHomeScreenState extends State<RealMlPlaylistHomeScreen> {
  static const String _itemsKey = 'real_mlkit_vault_items_v1';
  static const String _ocrKey = 'real_ml_ocr_v1';
  static const String _objKey = 'real_ml_obj_v1';
  static const String _poseKey = 'real_ml_pose_v1';

  final ImagePicker _picker = ImagePicker();

  bool _ocrEnabled = true;
  bool _objectEnabled = true;
  bool _poseEnabled = true;

  List<MediaVaultEntry> _items = [];
  bool _loading = true;
  bool _processing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    RealOnDeviceMlEngine.closeAll();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _ocrEnabled = prefs.getBool(_ocrKey) ?? true;
    _objectEnabled = prefs.getBool(_objKey) ?? true;
    _poseEnabled = prefs.getBool(_poseKey) ?? true;

    final raw = prefs.getString(_itemsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List;
        _items = list
            .map((e) => MediaVaultEntry.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList();
      } catch (_) {
        _items = [];
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveToggles() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_ocrKey, _ocrEnabled);
    await prefs.setBool(_objKey, _objectEnabled);
    await prefs.setBool(_poseKey, _poseEnabled);
  }

  Future<void> _saveItems() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _itemsKey,
      jsonEncode(_items.map((e) => e.toMap()).toList()),
    );
  }

  Future<void> _pickAndRunRealMl() async {
    try {
      final picked = await _picker.pickMultipleMedia(imageQuality: 85);
      if (picked.isEmpty) return;

      setState(() => _processing = true);
      final now = DateTime.now().millisecondsSinceEpoch;
      final List<MediaVaultEntry> added = [];

      for (int i = 0; i < picked.length; i++) {
        final path = picked[i].path;
        if (RealOnDeviceMlEngine.isVideoFile(path)) {
          added.add(
            MediaVaultEntry(
              id: '${now}_$i',
              path: path,
              isVideo: true,
              category: AutoMediaCategory.videos,
              mlResultLabel: 'ऑटो • वीडियो',
              addedAtMs: now,
            ),
          );
        } else {
          final res = await RealOnDeviceMlEngine.analyzeImage(
            filePath: path,
            useTextOcr: _ocrEnabled,
            useObjectDet: _objectEnabled,
            usePoseDet: _poseEnabled,
          );
          added.add(
            MediaVaultEntry(
              id: '${now}_$i',
              path: path,
              isVideo: false,
              category: res['category'] as AutoMediaCategory,
              mlResultLabel: res['label'] as String,
              addedAtMs: now,
            ),
          );
        }
      }

      setState(() {
        _items.insertAll(0, added);
        _processing = false;
      });
      await _saveItems();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${added.length} फ़ाइलें असली ML Kit मॉडल से प्रोसेस होकर लिस्ट में लग गईं!',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _processing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('दिक्कत आई: $e')),
        );
      }
    }
  }

  List<MediaVaultEntry> _itemsFor(AutoMediaCategory cat) {
    return _items.where((e) => e.category == cat).toList();
  }

  void _openCategory(AutoMediaCategory cat) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RealMlCategoryScreen(
          category: cat,
          initialItems: _itemsFor(cat),
          onMove: (id, target) async {
            final idx = _items.indexWhere((e) => e.id == id);
            if (idx != -1) {
              setState(() {
                _items[idx].category = target;
                _items[idx].isVideo = target == AutoMediaCategory.videos;
              });
              await _saveItems();
            }
          },
          onDelete: (id) async {
            setState(() => _items.removeWhere((e) => e.id == id));
            await _saveItems();
          },
        ),
      ),
    ).then((_) => setState(() {}));
  }

  IconData _iconFor(AutoMediaCategory cat) {
    switch (cat) {
      case AutoMediaCategory.documents:
        return Icons.description_outlined;
      case AutoMediaCategory.weddingPhotos:
        return Icons.favorite_border;
      case AutoMediaCategory.normalPhotos:
        return Icons.photo_outlined;
      case AutoMediaCategory.videos:
        return Icons.videocam_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'असली ML Kit ऑटो लिस्ट',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
            Text(
              '100% On-Device ML • Text + Object + Pose',
              style: TextStyle(fontSize: 12, color: Colors.purpleAccent),
            ),
          ],
        ),
      ),
      body: _loading || _processing
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 12),
                  Text(
                    _processing
                        ? 'असली ML Kit मॉडल फ़ोटो पढ़ रहे हैं...'
                        : 'लोड हो रहा है...',
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
              children: [
                const Text(
                  '3 Real On-Device ML Kit Models',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: Colors.purpleAccent,
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  color: const Color(0xFF171929),
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('ML Kit Text Recognition (OCR)'),
                        value: _ocrEnabled,
                        onChanged: (v) async {
                          setState(() => _ocrEnabled = v);
                          await _saveToggles();
                        },
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('ML Kit Object Detection'),
                        value: _objectEnabled,
                        onChanged: (v) async {
                          setState(() => _objectEnabled = v);
                          await _saveToggles();
                        },
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('ML Kit Pose Detection'),
                        value: _poseEnabled,
                        onChanged: (v) async {
                          setState(() => _poseEnabled = v);
                          await _saveToggles();
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'खुद-ब-खुद बनी लिस्ट्स',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 10),
                ...AutoMediaCategory.values.map((cat) {
                  final list = _itemsFor(cat);
                  final first = list.isNotEmpty ? list.first : null;

                  return Card(
                    color: const Color(0xFF171929),
                    margin: const EdgeInsets.only(bottom: 10),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _openCategory(cat),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                width: 58,
                                height: 58,
                                color: Colors.deepPurple.shade900,
                                child: first != null && !first.isVideo
                                    ? Image.file(
                                        File(first.path),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => Icon(
                                          _iconFor(cat),
                                          color: Colors.purpleAccent,
                                        ),
                                      )
                                    : Icon(
                                        _iconFor(cat),
                                        color: Colors.purpleAccent,
                                        size: 28,
                                      ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    cat.title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    cat.subtitle,
                                    style: TextStyle(
                                      color: Colors.grey.shade400,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            CircleAvatar(
                              radius: 15,
                              backgroundColor: Colors.deepPurple.shade800,
                              child: Text(
                                '${list.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _pickAndRunRealMl,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('फ़ोटो / वीडियो चुनें (ऑटो लिस्ट)'),
      ),
    );
  }
}

class RealMlCategoryScreen extends StatefulWidget {
  final AutoMediaCategory category;
  final List<MediaVaultEntry> initialItems;
  final Future<void> Function(String id, AutoMediaCategory target) onMove;
  final Future<void> Function(String id) onDelete;

  const RealMlCategoryScreen({
    super.key,
    required this.category,
    required this.initialItems,
    required this.onMove,
    required this.onDelete,
  });

  @override
  State<RealMlCategoryScreen> createState() => _RealMlCategoryScreenState();
}

class _RealMlCategoryScreenState extends State<RealMlCategoryScreen> {
  late List<MediaVaultEntry> _items;

  @override
  void initState() {
    super.initState();
    _items = List.from(widget.initialItems);
  }

  Future<void> _share(String path) async {
    if (!await File(path).exists()) return;
    await Share.shareXFiles([XFile(path)]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.category.title)),
      body: _items.isEmpty
          ? const Center(child: Text('इस लिस्ट में अभी कोई फ़ाइल नहीं है।'))
          : GridView.builder(
              padding: const EdgeInsets.all(12),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 0.82,
              ),
              itemCount: _items.length,
              itemBuilder: (context, index) {
                final item = _items[index];
                final fileName = item.path.split('/').last;

                return Card(
                  color: const Color(0xFF171929),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: item.isVideo
                            ? Container(
                                color: Colors.black,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(
                                      Icons.play_circle_fill,
                                      color: Colors.purpleAccent,
                                      size: 40,
                                    ),
                                    const SizedBox(height: 6),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: Text(
                                        fileName,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Image.file(
                                File(item.path),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Center(
                                  child: Icon(Icons.broken_image_outlined),
                                ),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          item.mlResultLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.purpleAccent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          IconButton(
                            tooltip: 'शेयर करें',
                            icon: const Icon(Icons.share, size: 20),
                            onPressed: () => _share(item.path),
                          ),
                          PopupMenuButton<AutoMediaCategory>(
                            tooltip: 'लिस्ट बदलें',
                            icon: const Icon(
                              Icons.drive_file_move_outlined,
                              size: 20,
                            ),
                            onSelected: (target) async {
                              await widget.onMove(item.id, target);
                              setState(() => _items.removeAt(index));
                            },
                            itemBuilder: (_) => AutoMediaCategory.values
                                .map(
                                  (t) => PopupMenuItem(
                                    value: t,
                                    child: Text(t.title),
                                  ),
                                )
                                .toList(),
                          ),
                          IconButton(
                            tooltip: 'हटाएँ',
                            icon: const Icon(Icons.delete_outline, size: 20),
                            onPressed: () async {
                              await widget.onDelete(item.id);
                              setState(() => _items.removeAt(index));
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
