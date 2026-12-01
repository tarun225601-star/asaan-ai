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
  runApp(const OfflineAutoVaultApp());
}

class OfflineAutoVaultApp extends StatelessWidget {
  const OfflineAutoVaultApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ऑफ़लाइन ML ऑटो लिस्ट',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0E0F1A),
      ),
      home: const AutoVaultHomeScreen(),
    );
  }
}

enum AutoListType {
  documents('डॉक्यूमेंट्स', 'ML OCR से पहचाने गए कागज़/बिल/कार्ड'),
  weddingPhotos('शादी के फ़ोटो', 'ML Pose / समारोह / शादी के फ़ोटो'),
  normalPhotos('साधारण फ़ोटो', 'ML Object / सामान्य तस्वीरें'),
  videos('वीडियो', 'चुने गए सभी वीडियो');

  final String title;
  final String subtitle;
  const AutoListType(this.title, this.subtitle);
}

class VaultMediaItem {
  final String id;
  final String path;
  bool isVideo;
  AutoListType listType;
  String mlTag;
  final int addedAtMs;

  VaultMediaItem({
    required this.id,
    required this.path,
    required this.isVideo,
    required this.listType,
    required this.mlTag,
    required this.addedAtMs,
  });

  Map toMap() {
    return {
      'id': id,
      'path': path,
      'isVideo': isVideo,
      'listType': listType.name,
      'mlTag': mlTag,
      'addedAtMs': addedAtMs,
    };
  }

  factory VaultMediaItem.fromMap(Map map) {
    final lName = map['listType'] as String? ?? AutoListType.normalPhotos.name;
    final matched = AutoListType.values.firstWhere(
      (e) => e.name == lName,
      orElse: () => AutoListType.normalPhotos,
    );
    return VaultMediaItem(
      id: map['id'] as String,
      path: map['path'] as String,
      isVideo: map['isVideo'] as bool? ?? false,
      listType: matched,
      mlTag: map['mlTag'] as String? ?? 'ML Kit',
      addedAtMs: map['addedAtMs'] as int? ?? 0,
    );
  }
}

class RealOfflineMlEngine {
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

  static bool isVideoPath(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.3gp') ||
        lower.endsWith('.webm');
  }

  static Future processPhoto({
    required String filePath,
    required bool ocrOn,
    required bool objOn,
    required bool poseOn,
  }) async {
    final inputImage = InputImage.fromFilePath(filePath);
    String extractedText = '';
    String objLabel = '';
    int poseCount = 0;

    if (ocrOn) {
      try {
        final res = await _textRecognizer.processImage(inputImage);
        extractedText = res.text.trim();
      } catch (_) {}
    }

    if (objOn) {
      try {
        final objs = await _objectDetector.processImage(inputImage);
        for (final obj in objs) {
          for (final lbl in obj.labels) {
            if (lbl.text.isNotEmpty) {
              objLabel =
                  '${lbl.text} (${(lbl.confidence * 100).toStringAsFixed(0)}%)';
              break;
            }
          }
          if (objLabel.isNotEmpty) break;
        }
      } catch (_) {}
    }

    if (poseOn) {
      try {
        final poses = await _poseDetector.processImage(inputImage);
        if (poses.isNotEmpty) {
          poseCount = poses.first.landmarks.length;
        }
      } catch (_) {}
    }

    final lowerText = extractedText.toLowerCase();
    final lowerPath = filePath.toLowerCase();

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
        'listType': AutoListType.documents,
        'tag': 'ML OCR • डॉक्यूमेंट',
      };
    }

    if (lowerPath.contains('wedding') ||
        lowerPath.contains('shaadi') ||
        lowerPath.contains('marriage') ||
        lowerPath.contains('dulhan') ||
        lowerPath.contains('baraat') ||
        lowerPath.contains('शादी')) {
      return {
        'listType': AutoListType.weddingPhotos,
        'tag': poseCount > 0 ? 'ML Pose ($poseCount) • शादी' : 'शादी फ़ोटो',
      };
    }

    if (poseCount >= 12) {
      return {
        'listType': AutoListType.normalPhotos,
        'tag': 'ML Pose ($poseCount pts)',
      };
    }

    if (objLabel.isNotEmpty) {
      return {
        'listType': AutoListType.normalPhotos,
        'tag': 'ML Obj: $objLabel',
      };
    }

    return {
      'listType': AutoListType.normalPhotos,
      'tag': 'ML Kit • साधारण फ़ोटो',
    };
  }

  static Future close() async {
    await _textRecognizer.close();
    await _objectDetector.close();
    await _poseDetector.close();
  }
}

class AutoVaultHomeScreen extends StatefulWidget {
  const AutoVaultHomeScreen({super.key});

  @override
  State createState() {
    return _AutoVaultHomeScreenState();
  }
}

class _AutoVaultHomeScreenState extends State {
  static const String _itemsKey = 'compat_ml_vault_items_v1';
  static const String _ocrKey = 'compat_ml_ocr_v1';
  static const String _objKey = 'compat_ml_obj_v1';
  static const String _poseKey = 'compat_ml_pose_v1';

  final ImagePicker _picker = ImagePicker();

  bool _ocrEnabled = true;
  bool _objEnabled = true;
  bool _poseEnabled = true;

  List _items = [];
  bool _loading = true;
  bool _processing = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    RealOfflineMlEngine.close();
    super.dispose();
  }

  Future _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    _ocrEnabled = prefs.getBool(_ocrKey) ?? true;
    _objEnabled = prefs.getBool(_objKey) ?? true;
    _poseEnabled = prefs.getBool(_poseKey) ?? true;

    final raw = prefs.getString(_itemsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List;
        _items = list.map((e) => VaultMediaItem.fromMap(e as Map)).toList();
      } catch (_) {
        _items = [];
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future _saveSwitches() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_ocrKey, _ocrEnabled);
    await prefs.setBool(_objKey, _objEnabled);
    await prefs.setBool(_poseKey, _poseEnabled);
  }

  Future _saveItems() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _itemsKey,
      jsonEncode(_items.map((e) => (e as VaultMediaItem).toMap()).toList()),
    );
  }

  Future _pickAndAutoSort() async {
    try {
      final picked = await _picker.pickMultipleMedia(imageQuality: 85);
      if (picked.isEmpty) return;

      setState(() => _processing = true);
      final now = DateTime.now().millisecondsSinceEpoch;
      final List added = [];

      for (int i = 0; i < picked.length; i++) {
        final path = picked[i].path;
        if (RealOfflineMlEngine.isVideoPath(path)) {
          added.add(
            VaultMediaItem(
              id: '${now}_$i',
              path: path,
              isVideo: true,
              listType: AutoListType.videos,
              mlTag: 'ऑटो • वीडियो',
              addedAtMs: now,
            ),
          );
        } else {
          final res = await RealOfflineMlEngine.processPhoto(
            filePath: path,
            ocrOn: _ocrEnabled,
            objOn: _objEnabled,
            poseOn: _poseEnabled,
          );
          added.add(
            VaultMediaItem(
              id: '${now}_$i',
              path: path,
              isVideo: false,
              listType: res['listType'] as AutoListType,
              mlTag: res['tag'] as String,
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
            '${added.length} फ़ाइलें ML मॉडल से छंटकर लिस्ट में सेव हो गईं!',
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

  List _itemsFor(AutoListType type) {
    return _items.where((item) => (item as VaultMediaItem).listType == type).toList();
  }

  void _openList(AutoListType type) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) {
          return VaultListDetailScreen(
            listType: type,
            initialItems: _itemsFor(type),
            onMove: (id, target) async {
              final idx = _items.indexWhere((e) => (e as VaultMediaItem).id == id);
              if (idx != -1) {
                setState(() {
                  (_items[idx] as VaultMediaItem).listType = target;
                  (_items[idx] as VaultMediaItem).isVideo =
                      target == AutoListType.videos;
                });
                await _saveItems();
              }
            },
            onDelete: (id) async {
              setState(() => _items.removeWhere((e) => (e as VaultMediaItem).id == id));
              await _saveItems();
            },
          );
        },
      ),
    ).then((_) => setState(() {}));
  }

  IconData _iconFor(AutoListType type) {
    switch (type) {
      case AutoListType.documents:
        return Icons.description_outlined;
      case AutoListType.weddingPhotos:
        return Icons.favorite_border;
      case AutoListType.normalPhotos:
        return Icons.photo_outlined;
      case AutoListType.videos:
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
              'ऑफ़लाइन ML ऑटो लिस्ट',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
            Text(
              '100% ऑफ़लाइन • OCR + Object + Pose',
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
                        ? 'ML मॉडल फ़ोटो छांट रहे हैं...'
                        : 'लोड हो रहा है...',
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
              children: [
                const Text(
                  'Offline ML Models',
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
                          await _saveSwitches();
                        },
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('ML Kit Object Detection'),
                        value: _objEnabled,
                        onChanged: (v) async {
                          setState(() => _objEnabled = v);
                          await _saveSwitches();
                        },
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        title: const Text('ML Kit Pose Detection'),
                        value: _poseEnabled,
                        onChanged: (v) async {
                          setState(() => _poseEnabled = v);
                          await _saveSwitches();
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
                ...AutoListType.values.map((type) {
                  final list = _itemsFor(type);
                  final first = list.isNotEmpty ? list.first as VaultMediaItem : null;

                  return Card(
                    color: const Color(0xFF171929),
                    margin: const EdgeInsets.only(bottom: 10),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _openList(type),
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
                                          _iconFor(type),
                                          color: Colors.purpleAccent,
                                        ),
                                      )
                                    : Icon(
                                        _iconFor(type),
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
                                    type.title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    type.subtitle,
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
        onPressed: _pickAndAutoSort,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('फ़ोटो / वीडियो चुनें (ऑटो लिस्ट)'),
      ),
    );
  }
}

class VaultListDetailScreen extends StatefulWidget {
  final AutoListType listType;
  final List initialItems;
  final Function onMove;
  final Function onDelete;

  const VaultListDetailScreen({
    super.key,
    required this.listType,
    required this.initialItems,
    required this.onMove,
    required this.onDelete,
  });

  @override
  State createState() {
    return _VaultListDetailScreenState();
  }
}

class _VaultListDetailScreenState extends State {
  late List _items;

  @override
  void initState() {
    super.initState();
    final detailWidget = widget as VaultListDetailScreen;
    _items = List.from(detailWidget.initialItems);
  }

  Future _share(String path) async {
    if (!await File(path).exists()) return;
    await Share.shareXFiles([XFile(path)]);
  }

  @override
  Widget build(BuildContext context) {
    final detailWidget = widget as VaultListDetailScreen;
    return Scaffold(
      appBar: AppBar(title: Text(detailWidget.listType.title)),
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
                final item = _items[index] as VaultMediaItem;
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
                          item.mlTag,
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
                          PopupMenuButton(
                            tooltip: 'लिस्ट बदलें',
                            icon: const Icon(
                              Icons.drive_file_move_outlined,
                              size: 20,
                            ),
                            onSelected: (target) async {
                              await detailWidget.onMove(item.id, target);
                              setState(() => _items.removeAt(index));
                            },
                            itemBuilder: (_) {
                              return AutoListType.values.map((t) {
                                return PopupMenuItem(
                                  value: t,
                                  child: Text(t.title),
                                );
                              }).toList();
                            },
                          ),
                          IconButton(
                            tooltip: 'हटाएँ',
                            icon: const Icon(Icons.delete_outline, size: 20),
                            onPressed: () async {
                              await detailWidget.onDelete(item.id);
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
