import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TrickVaultMasterApp());
}

class TrickVaultMasterApp extends StatelessWidget {
  const TrickVaultMasterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ट्रिक मास्टर',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.green,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0F0D),
      ),
      home: const TrickVaultMasterScreen(),
    );
  }
}

class SavedTrapTrick {
  final String id;
  final String drillMode;
  final String trapSummary;
  final String trickBody;
  final String createdAtText;

  SavedTrapTrick({
    required this.id,
    required this.drillMode,
    required this.trapSummary,
    required this.trickBody,
    required this.createdAtText,
  });

  Map toMap() {
    return {
      'id': id,
      'drillMode': drillMode,
      'trapSummary': trapSummary,
      'trickBody': trickBody,
      'createdAtText': createdAtText,
    };
  }

  factory SavedTrapTrick.fromMap(Map map) {
    return SavedTrapTrick(
      id: map['id'] as String,
      drillMode: map['drillMode'] as String? ?? 'ट्रैप ब्रेकर',
      trapSummary: map['trapSummary'] as String? ?? '',
      trickBody: map['trickBody'] as String? ?? '',
      createdAtText: map['createdAtText'] as String? ?? '',
    );
  }
}

class TrickVaultMasterScreen extends StatefulWidget {
  const TrickVaultMasterScreen({super.key});

  @override
  State createState() {
    return _TrickVaultMasterScreenState();
  }
}

class _TrickVaultMasterScreenState extends State {
  static const String _vaultKey = 'trick_vault_master_v1';
  static const String _apiKeyPref = 'trick_vault_api_key_v1';
  static const String _apiUrlPref = 'trick_vault_api_url_v1';
  static const String _modelPref = 'trick_vault_model_v1';
  static const String _langPref = 'trick_vault_lang_v1';

  final ImagePicker _picker = ImagePicker();
  final TextEditingController _questionCtrl = TextEditingController();

  Timer? _typeTimer;
  bool _isSolving = false;
  bool _isTypingTrick = false;
  bool _soundEnabled = true;
  String? _capturedPhotoPath;

  String _apiKey = '';
  String _apiUrl = 'https://api.groq.com/openai/v1/chat/completions';
  String _modelId = 'qwen/qwen3.8-27b';
  String _teachLang = 'Hindi (हिन्दी)';
  String _drillMode = 'एग्ज़ाम ट्रैप तोड़ो';

  String _fullTrickText = '';
  String _visibleTrickText = '';
  List _savedTricks = [];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _typeTimer?.cancel();
    _questionCtrl.dispose();
    super.dispose();
  }

  Future _loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    _apiKey = prefs.getString(_apiKeyPref) ?? '';
    _apiUrl = prefs.getString(_apiUrlPref) ??
        'https://api.groq.com/openai/v1/chat/completions';
    _modelId = prefs.getString(_modelPref) ?? 'qwen/qwen3.8-27b';
    _teachLang = prefs.getString(_langPref) ?? 'Hindi (हिन्दी)';

    final rawVault = prefs.getString(_vaultKey);
    if (rawVault != null && rawVault.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawVault) as List;
        _savedTricks =
            decoded.map((e) => SavedTrapTrick.fromMap(e as Map)).toList();
      } catch (_) {}
    }

    if (mounted) setState(() {});
  }

  Future _saveVault() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _vaultKey,
      jsonEncode(
        _savedTricks.map((e) => (e as SavedTrapTrick).toMap()).toList(),
      ),
    );
  }

  Future _saveEndpointSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_apiKeyPref, _apiKey.trim());
    await prefs.setString(_apiUrlPref, _apiUrl.trim());
    await prefs.setString(_modelPref, _modelId.trim());
    await prefs.setString(_langPref, _teachLang);
  }

  void _playKeyCutSound() {
    if (!_soundEnabled) return;
    SystemSound.play(SystemSoundType.click);
    HapticFeedback.selectionClick();
  }

  void _startTypewriterTrick(String fullText) {
    final clean = fullText.trim();
    if (clean.isEmpty) return;

    _typeTimer?.cancel();
    final List chunks = [];
    const int step = 18;
    for (int i = 0; i < clean.length; i += step) {
      final int end = (i + step < clean.length) ? i + step : clean.length;
      chunks.add(clean.substring(0, end));
    }

    int idx = 0;
    setState(() {
      _fullTrickText = clean;
      _visibleTrickText = '';
      _isTypingTrick = true;
    });

    _typeTimer = Timer.periodic(const Duration(milliseconds: 55), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (idx < chunks.length) {
        setState(() {
          _visibleTrickText = chunks[idx].toString();
        });
        _playKeyCutSound();
        idx++;
      } else {
        timer.cancel();
        _playKeyCutSound();
        setState(() {
          _visibleTrickText = _fullTrickText;
          _isTypingTrick = false;
        });
      }
    });
  }

  Future _runTrapBreaker({String? photoPath, String? typedQuestion}) async {
    final cleanKey = _apiKey.trim();
    final cleanUrl = _apiUrl.trim();
    final cleanModel =
        _modelId.trim().isEmpty ? 'qwen/qwen3.8-27b' : _modelId.trim();
    final qText = (typedQuestion ?? _questionCtrl.text).trim();

    if (cleanKey.isEmpty || cleanUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('सेटिंग्स में अपना API URL, Key और Model ID डालें।'),
        ),
      );
      return;
    }

    if ((photoPath == null || photoPath.isEmpty) && qText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('सवाल की फ़ोटो खींचें या सवाल लिखें।')),
      );
      return;
    }

    setState(() {
      _isSolving = true;
      _fullTrickText = '';
      _visibleTrickText = '';
    });

    try {
      final prompt =
          'You are a street-smart exam trap-breaker and short-trick coach (mode: $_drillMode). '
          'Do NOT give long textbook lectures. Teach in $_teachLang what textbook chats miss:\n'
          '1. 🎯 सवाल का असली पेंच (Where students get trapped)\n'
          '2. ⚡ 1-लाइन शॉर्ट ट्रिक (Fast shortcut formula/rule)\n'
          '3. ✂️ फ़ालतू स्टेप काटकर हल (Quick solve without slow steps)\n'
          '4. 🚫 ग़लत ऑप्शन कट करने का नियम (Elimination rule)\n'
          '${qText.isNotEmpty ? "Question: $qText\n" : ""}';

      final List contentParts = [
        {'type': 'text', 'text': prompt}
      ];

      if (photoPath != null && photoPath.isNotEmpty) {
        final bytes = await File(photoPath).readAsBytes();
        final b64 = base64Encode(bytes);
        contentParts.add({
          'type': 'image_url',
          'image_url': {'url': 'data:image/jpeg;base64,$b64'}
        });
      }

      final response = await http.post(
        Uri.parse(cleanUrl),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $cleanKey',
        },
        body: jsonEncode({
          'model': cleanModel,
          'temperature': 0.25,
          'messages': [
            {
              'role': 'user',
              'content': contentParts,
            }
          ]
        }),
      );

      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }

      final decoded = jsonDecode(response.body) as Map;
      final choices = decoded['choices'] as List;
      final msg = (choices.first as Map)['message'] as Map;
      final answerText = (msg['content'] as String? ?? '').trim();

      if (mounted) {
        setState(() => _isSolving = false);
      }

      if (answerText.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ट्रिक नहीं बन पाई—साफ़ फ़ोटो लें।')),
        );
        return;
      }

      _startTypewriterTrick(answerText);
    } catch (e) {
      if (mounted) setState(() => _isSolving = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('एरर: $e')),
      );
    }
  }

  Future _clickQuestionPhoto() async {
    _playKeyCutSound();
    final XFile? photo = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 1400,
    );
    if (photo == null) return;

    setState(() => _capturedPhotoPath = photo.path);
    await _runTrapBreaker(photoPath: photo.path);
  }

  Future _saveTrickToVault() async {
    final textToSave =
        _fullTrickText.isNotEmpty ? _fullTrickText : _visibleTrickText;
    if (textToSave.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('पहले सवाल की ट्रिक निकालें।')),
      );
      return;
    }

    _typeTimer?.cancel();
    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final entry = SavedTrapTrick(
      id: '${now.millisecondsSinceEpoch}',
      drillMode: _drillMode,
      trapSummary: _questionCtrl.text.trim().isEmpty
          ? 'फ़ोटो सवाल ट्रिक'
          : _questionCtrl.text.trim(),
      trickBody: textToSave.trim(),
      createdAtText: stamp,
    );

    _playKeyCutSound();
    setState(() {
      _savedTricks.insert(0, entry);
      _visibleTrickText = _fullTrickText;
      _isTypingTrick = false;
    });

    await _saveVault();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('ट्रिक तिजोरी में सेव हो गई!')),
    );
  }

  void _openSettingsSheet() {
    final apiKeyCtrl = TextEditingController(text: _apiKey);
    final apiUrlCtrl = TextEditingController(text: _apiUrl);
    final modelCtrl = TextEditingController(text: _modelId);

    const List langs = [
      'Hindi (हिन्दी)',
      'English',
      'Hinglish',
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171C19),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.86,
              minChildSize: 0.5,
              maxChildSize: 0.96,
              builder: (_, sc) {
                return ListView(
                  controller: sc,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    14,
                    16,
                    MediaQuery.of(ctx).viewInsets.bottom + 24,
                  ),
                  children: [
                    const Text(
                      'सेटिंग्स • एंडपॉइंट, मॉडल व ट्रिक तिजोरी',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF212924),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Vision एंडपॉइंट व मॉडल (खुद लिखकर डालें)',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.amberAccent,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: apiUrlCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Chat Completions URL',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: apiKeyCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'API Key',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: modelCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Model ID',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField(
                            value: langs.contains(_teachLang)
                                ? _teachLang
                                : langs.first,
                            decoration: const InputDecoration(
                              labelText: 'भाषा',
                              border: OutlineInputBorder(),
                            ),
                            items: langs.map((l) {
                              return DropdownMenuItem(
                                value: l.toString(),
                                child: Text(l.toString()),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() => _teachLang = val.toString());
                                setSheetState(() {});
                              }
                            },
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              onPressed: () async {
                                _apiKey = apiKeyCtrl.text.trim();
                                _apiUrl = apiUrlCtrl.text.trim();
                                _modelId = modelCtrl.text.trim().isEmpty
                                    ? 'qwen/qwen3.8-27b'
                                    : modelCtrl.text.trim();
                                await _saveEndpointSettings();
                                setState(() {});
                                if (!ctx.mounted) return;
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(
                                    content: Text('सेटिंग सेव हो गई!'),
                                  ),
                                );
                              },
                              child: const Text('सेटिंग सेव करें'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      title: const Text(
                        'टाइपिंग "कट-कट" आवाज़',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      value: _soundEnabled,
                      onChanged: (v) {
                        setState(() => _soundEnabled = v);
                        setSheetState(() {});
                      },
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF212924),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'सेव ट्रिक तिजोरी (${_savedTricks.length})',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.greenAccent,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (_savedTricks.isEmpty)
                            const Text(
                              'अभी कोई ट्रिक सेव नहीं है।',
                              style: TextStyle(fontSize: 15, color: Colors.grey),
                            )
                          else
                            ...List.generate(_savedTricks.length, (i) {
                              final item = _savedTricks[i] as SavedTrapTrick;
                              return ListTile(
                                title: Text(
                                  '${item.drillMode} • ${item.trapSummary}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                subtitle: Text(
                                  item.createdAtText,
                                  style: const TextStyle(fontSize: 13),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.visibility),
                                      onPressed: () {
                                        Navigator.pop(ctx);
                                        _startTypewriterTrick(item.trickBody);
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.share),
                                      onPressed: () => Share.share(item.trickBody),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () async {
                                        _savedTricks.removeAt(i);
                                        await _saveVault();
                                        setSheetState(() {});
                                        setState(() {});
                                      },
                                    ),
                                  ],
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    const List modes = [
      'एग्ज़ाम ट्रैप तोड़ो',
      'ऑप्शन कट ट्रिक',
      '10-सेकंड शॉर्टकट',
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B0F0D),
        title: const Text(
          'ट्रिक मास्टर',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'सवाल की फ़ोटो खींचें',
            icon: _isSolving
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Icon(
                    Icons.camera_alt,
                    size: 26,
                    color: Colors.amberAccent,
                  ),
            onPressed: _isSolving ? null : _clickQuestionPhoto,
          ),
          IconButton(
            tooltip: 'कट-कट आवाज़',
            icon: Icon(
              _soundEnabled ? Icons.volume_up : Icons.volume_off,
              color: _soundEnabled ? Colors.greenAccent : Colors.grey,
            ),
            onPressed: () {
              setState(() => _soundEnabled = !_soundEnabled);
              _playKeyCutSound();
            },
          ),
          TextButton.icon(
            onPressed: _openSettingsSheet,
            icon: const Icon(Icons.settings, size: 22, color: Colors.greenAccent),
            label: Text(
              'सेटिंग्स (${_savedTricks.length})',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.greenAccent,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF15221B),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.green, width: 2),
            ),
            child: Column(
              children: [
                GestureDetector(
                  onTap: _isSolving ? null : _clickQuestionPhoto,
                  child: const CircleAvatar(
                    radius: 46,
                    backgroundColor: Colors.green,
                    child: Icon(
                      Icons.camera_alt,
                      size: 46,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _isSolving
                      ? 'ट्रैप तोड़कर शॉर्ट ट्रिक निकाल रहा है...'
                      : 'सवाल की फ़ोटो क्लिक करो',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'मॉडल: $_modelId • $_teachLang',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Colors.greenAccent),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: modes.map((m) {
                      final mStr = m.toString();
                      final active = _drillMode == mStr;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(
                            mStr,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          selected: active,
                          selectedColor: Colors.green.shade700,
                          onSelected: (_) {
                            _playKeyCutSound();
                            setState(() => _drillMode = mStr);
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                if (_capturedPhotoPath != null) ...[
                  const SizedBox(height: 12),
                  Stack(
                    alignment: Alignment.topRight,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.file(
                          File(_capturedPhotoPath!),
                          height: 175,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ),
                      IconButton(
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black54,
                        ),
                        icon: const Icon(Icons.close, color: Colors.white),
                        onPressed: () =>
                            setState(() => _capturedPhotoPath = null),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _questionCtrl,
                  style: const TextStyle(fontSize: 17),
                  decoration: const InputDecoration(
                    hintText: 'या यहाँ सवाल लिखें (वैकल्पिक)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => _playKeyCutSound(),
                  onSubmitted: (v) => _runTrapBreaker(
                    photoPath: _capturedPhotoPath,
                    typedQuestion: v,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: _isSolving
                        ? null
                        : () {
                            _playKeyCutSound();
                            _runTrapBreaker(
                              photoPath: _capturedPhotoPath,
                              typedQuestion: _questionCtrl.text,
                            );
                          },
                    child: const Text(
                      'ट्रैप तोड़ो व ट्रिक दो',
                      style:
                          TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_visibleTrickText.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF171C19),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.green.withOpacity(0.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '⚡ $_drillMode',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.amberAccent,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.share, color: Colors.greenAccent),
                        onPressed: () => Share.share(_visibleTrickText),
                      ),
                    ],
                  ),
                  const Divider(color: Colors.white12),
                  SelectableText(
                    _visibleTrickText,
                    style: const TextStyle(
                      fontSize: 17,
                      height: 1.45,
                      color: Colors.white,
                    ),
                  ),
                  if (_isTypingTrick)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        '⌨️ ट्रिक टाइप हो रही है...',
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.amberAccent,
                        ),
                      ),
                    ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green,
                      ),
                      onPressed: _saveTrickToVault,
                      icon: const Icon(Icons.bookmark_add, size: 22),
                      label: const Text(
                        'ट्रिक तिजोरी में सेव करो',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
