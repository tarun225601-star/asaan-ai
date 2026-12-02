import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PadhaiGeminiMasterApp());
}

class PadhaiGeminiMasterApp extends StatelessWidget {
  const PadhaiGeminiMasterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'पढ़ाई मास्टर',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.green,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0F0D),
      ),
      home: const PadhaiGeminiMasterScreen(),
    );
  }
}

class SavedTrickNote {
  final String id;
  final String modeName;
  final String titleText;
  final String trickContent;
  final String createdAtText;

  SavedTrickNote({
    required this.id,
    required this.modeName,
    required this.titleText,
    required this.trickContent,
    required this.createdAtText,
  });

  Map toMap() {
    return {
      'id': id,
      'modeName': modeName,
      'titleText': titleText,
      'trickContent': trickContent,
      'createdAtText': createdAtText,
    };
  }

  factory SavedTrickNote.fromMap(Map map) {
    return SavedTrickNote(
      id: map['id'] as String,
      modeName: map['modeName'] as String? ?? 'शॉर्ट ट्रिक',
      titleText: map['titleText'] as String? ?? '',
      trickContent: map['trickContent'] as String? ?? '',
      createdAtText: map['createdAtText'] as String? ?? '',
    );
  }
}

class ChatTurn {
  final String role;
  final String text;

  ChatTurn({
    required this.role,
    required this.text,
  });
}

class PadhaiGeminiMasterScreen extends StatefulWidget {
  const PadhaiGeminiMasterScreen({super.key});

  @override
  State createState() {
    return _PadhaiGeminiMasterScreenState();
  }
}

class _PadhaiGeminiMasterScreenState extends State {
  static const String _notesKey = 'padhai_gemini_notes_v1';
  static const String _apiKeyPref = 'padhai_gemini_api_key_v1';
  static const String _modelPref = 'padhai_gemini_model_v1';
  static const String _langPref = 'padhai_gemini_lang_v1';

  final ImagePicker _picker = ImagePicker();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();

  final TextEditingController _questionCtrl = TextEditingController();
  final TextEditingController _chatInputCtrl = TextEditingController();

  Timer? _typeTimer;
  bool _isSolving = false;
  bool _isChatSending = false;
  bool _isTypingTrick = false;
  bool _soundEnabled = true;
  bool _speechReady = false;
  bool _isListeningChat = false;
  bool _isSpeaking = false;
  String? _capturedPhotoPath;

  String _geminiApiKey = '';
  String _geminiModel = 'gemini-3.1-flash-lite';
  String _teachLang = 'Hindi (हिन्दी)';
  String _selectedMode = 'शॉर्ट ट्रिक';

  String _fullOutput = '';
  String _visibleOutput = '';
  List _savedNotes = [];
  List _chatHistory = [];

  @override
  void initState() {
    super.initState();
    _initTtsAndSpeech();
    _loadAll();
  }

  @override
  void dispose() {
    _typeTimer?.cancel();
    _speech.stop();
    _tts.stop();
    _questionCtrl.dispose();
    _chatInputCtrl.dispose();
    super.dispose();
  }

  Future _initTtsAndSpeech() async {
    try {
      await _tts.setLanguage('hi-IN');
      await _tts.setSpeechRate(0.48);
      await _tts.setPitch(1.0);
      _tts.setCompletionHandler(() {
        if (mounted) setState(() => _isSpeaking = false);
      });
      _tts.setCancelHandler(() {
        if (mounted) setState(() => _isSpeaking = false);
      });
      _tts.setErrorHandler((_) {
        if (mounted) setState(() => _isSpeaking = false);
      });
    } catch (_) {}

    try {
      _speechReady = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (mounted) setState(() => _isListeningChat = false);
          }
        },
        onError: (_) {
          if (mounted) setState(() => _isListeningChat = false);
        },
      );
    } catch (_) {
      _speechReady = false;
    }

    if (mounted) setState(() {});
  }

  Future _speakFullText(String text) async {
    final clean = _cleanDisplayText(text);
    if (clean.isEmpty) return;

    if (_isSpeaking) {
      await _tts.stop();
      if (mounted) setState(() => _isSpeaking = false);
      return;
    }

    _playKeyCutSound();
    if (mounted) setState(() => _isSpeaking = true);

    try {
      final bool isEnglishOnly =
          _teachLang.toLowerCase().contains('english') &&
              !RegExp(r'[\u0900-\u097F]').hasMatch(clean);
      await _tts.setLanguage(isEnglishOnly ? 'en-IN' : 'hi-IN');
      await _tts.speak(clean);
    } catch (_) {
      if (mounted) setState(() => _isSpeaking = false);
    }
  }

  Future _toggleChatMic() async {
    _playKeyCutSound();
    if (!_speechReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('माइक चालू नहीं है—चैट बॉक्स में लिखकर पूछें।'),
        ),
      );
      return;
    }

    if (_isListeningChat) {
      await _speech.stop();
      setState(() => _isListeningChat = false);
      if (_chatInputCtrl.text.trim().isNotEmpty) {
        await _sendGeminiChat(_chatInputCtrl.text);
      }
      return;
    }

    await _tts.stop();
    setState(() {
      _isListeningChat = true;
      _isSpeaking = false;
    });

    await _speech.listen(
      localeId: 'hi_IN',
      listenMode: stt.ListenMode.dictation,
      partialResults: true,
      listenFor: const Duration(seconds: 45),
      pauseFor: const Duration(seconds: 5),
      onResult: (result) {
        setState(() => _chatInputCtrl.text = result.recognizedWords);
        if (result.finalResult) {
          setState(() => _isListeningChat = false);
          if (result.recognizedWords.trim().isNotEmpty) {
            _sendGeminiChat(result.recognizedWords);
          }
        }
      },
    );
  }

  Future _loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    _geminiApiKey = prefs.getString(_apiKeyPref) ?? '';
    _geminiModel = prefs.getString(_modelPref) ?? 'gemini-3.1-flash-lite';
    _teachLang = prefs.getString(_langPref) ?? 'Hindi (हिन्दी)';

    final rawNotes = prefs.getString(_notesKey);
    if (rawNotes != null && rawNotes.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawNotes) as List;
        _savedNotes =
            decoded.map((e) => SavedTrickNote.fromMap(e as Map)).toList();
      } catch (_) {}
    }

    if (mounted) setState(() {});
  }

  Future _saveNotes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _notesKey,
      jsonEncode(_savedNotes.map((e) => (e as SavedTrickNote).toMap()).toList()),
    );
  }

  Future _saveGeminiSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_apiKeyPref, _geminiApiKey.trim());
    await prefs.setString(_modelPref, _geminiModel.trim());
    await prefs.setString(_langPref, _teachLang);
  }

  void _playKeyCutSound() {
    if (!_soundEnabled) return;
    SystemSound.play(SystemSoundType.click);
    HapticFeedback.selectionClick();
  }

  String _cleanDisplayText(String raw) {
    String out = raw;
    out = out.replaceAll('**', '');
    out = out.replaceAll('###', '');
    out = out.replaceAll('##', '');
    out = out.replaceAll('---', '------------------------------');
    out = out.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim();
  }

  void _startTypewriter(String rawText) {
    final clean = _cleanDisplayText(rawText);
    if (clean.isEmpty) return;

    _typeTimer?.cancel();
    final List chunks = [];
    const int step = 20;
    for (int i = 0; i < clean.length; i += step) {
      final int end = (i + step < clean.length) ? i + step : clean.length;
      chunks.add(clean.substring(0, end));
    }

    int idx = 0;
    setState(() {
      _fullOutput = clean;
      _visibleOutput = '';
      _isTypingTrick = true;
    });

    _typeTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (idx < chunks.length) {
        setState(() {
          _visibleOutput = chunks[idx].toString();
        });
        _playKeyCutSound();
        idx++;
      } else {
        timer.cancel();
        _playKeyCutSound();
        setState(() {
          _visibleOutput = _fullOutput;
          _isTypingTrick = false;
        });
      }
    });
  }

  Future _callGeminiGenerate(String promptText, {String? photoPath}) async {
    final cleanKey = _geminiApiKey.trim();
    if (cleanKey.isEmpty) {
      throw Exception('सेटिंग्स में पहले Gemini API Key (AIza...) डालें।');
    }

    final cleanModel = _geminiModel.trim().isEmpty
        ? 'gemini-3.1-flash-lite'
        : _geminiModel.trim();

    final List parts = [
      {'text': promptText}
    ];

    if (photoPath != null && photoPath.isNotEmpty) {
      final bytes = await File(photoPath).readAsBytes();
      final b64 = base64Encode(bytes);
      parts.add({
        'inline_data': {
          'mime_type': 'image/jpeg',
          'data': b64,
        }
      });
    }

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$cleanModel:generateContent?key=$cleanKey',
    );

    final response = await http.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'contents': [
          {'parts': parts}
        ],
        'generationConfig': {'temperature': 0.25},
      }),
    );

    if (response.statusCode != 200) {
      throw Exception('Gemini ${response.statusCode}: ${response.body}');
    }

    final decoded = jsonDecode(response.body) as Map;
    final candidates = decoded['candidates'] as List;
    final contentMap = (candidates.first as Map)['content'] as Map;
    final respParts = contentMap['parts'] as List;
    return _cleanDisplayText(
      ((respParts.first as Map)['text'] as String? ?? '').trim(),
    );
  }

  Future _askGeminiMaster({String? photoPath, String? typedText}) async {
    final extraText = (typedText ?? _questionCtrl.text).trim();
    if ((photoPath == null || photoPath.isEmpty) && extraText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('फ़ोटो खींचें या सवाल/लाइन लिखें।')),
      );
      return;
    }

    setState(() {
      _isSolving = true;
      _fullOutput = '';
      _visibleOutput = '';
    });

    try {
      final prompt =
          'You are "पढ़ाई मास्टर" teaching in $_teachLang. Mode: $_selectedMode. '
          'CRITICAL RULES:\n'
          '1. First read ONLY what is actually written in the image or text. Never invent fake questions or fake options.\n'
          '2. If the image is lines/essay/notes, extract the real lines faithfully, then give an easy memory trick and key points.\n'
          '3. If it is a question/math/exam problem, give a clear short trick, fast solve, and key trap to watch.\n'
          '4. Output clean plain text without markdown symbols like ** or ###.\n'
          '${extraText.isNotEmpty ? "Text input: $extraText\n" : ""}';

      final answerText =
          await _callGeminiGenerate(prompt, photoPath: photoPath);

      if (mounted) {
        setState(() => _isSolving = false);
      }

      if (answerText.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('जवाब नहीं आया—साफ़ फ़ोटो लें।')),
        );
        return;
      }

      _startTypewriter(answerText);
    } catch (e) {
      if (mounted) setState(() => _isSolving = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gemini एरर: $e')),
      );
    }
  }

  Future _sendGeminiChat(String rawMsg) async {
    final msg = rawMsg.trim();
    if (msg.isEmpty || _isChatSending) return;

    await _speech.stop();
    setState(() {
      _isListeningChat = false;
      _isChatSending = true;
      _chatHistory.add(ChatTurn(role: 'user', text: msg));
      _chatInputCtrl.clear();
    });
    _playKeyCutSound();

    try {
      final recentContext = _chatHistory
          .skip(_chatHistory.length > 6 ? _chatHistory.length - 6 : 0)
          .map((t) {
            final turn = t as ChatTurn;
            return '${turn.role == "user" ? "Student" : "Master"}: ${turn.text}';
          })
          .join('\n');

      final prompt =
          'You are "पढ़ाई मास्टर" in a live chat box. Reply in $_teachLang with short tricks and clear explanation. '
          'Do not use markdown symbols like ** or ###.\n'
          'Conversation:\n$recentContext\n'
          'Reply clearly to the latest student message.';

      final reply = await _callGeminiGenerate(prompt);

      if (!mounted) return;
      setState(() {
        _isChatSending = false;
        _chatHistory.add(
          ChatTurn(
            role: 'ai',
            text: reply.isEmpty ? 'जवाब नहीं मिल पाया।' : reply,
          ),
        );
      });
      _playKeyCutSound();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isChatSending = false;
        _chatHistory.add(
          ChatTurn(role: 'ai', text: 'एरर: $e'),
        );
      });
    }
  }

  Future _clickPhoto() async {
    _playKeyCutSound();
    final XFile? photo = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 1400,
    );
    if (photo == null) return;

    setState(() => _capturedPhotoPath = photo.path);
    await _askGeminiMaster(photoPath: photo.path);
  }

  Future _saveNote() async {
    final textToSave =
        _fullOutput.isNotEmpty ? _fullOutput : _visibleOutput;
    if (textToSave.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('पहले ट्रिक या नोट निकालें।')),
      );
      return;
    }

    _typeTimer?.cancel();
    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final note = SavedTrickNote(
      id: '${now.millisecondsSinceEpoch}',
      modeName: _selectedMode,
      titleText: _questionCtrl.text.trim().isEmpty
          ? 'फ़ोटो नोट'
          : _questionCtrl.text.trim(),
      trickContent: textToSave.trim(),
      createdAtText: stamp,
    );

    _playKeyCutSound();
    setState(() {
      _savedNotes.insert(0, note);
      _visibleOutput = _fullOutput;
      _isTypingTrick = false;
    });

    await _saveNotes();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('सेव हो गया!')),
    );
  }

  void _openSettingsSheet() {
    final keyCtrl = TextEditingController(text: _geminiApiKey);
    final modelCtrl = TextEditingController(text: _geminiModel);

    const List geminiModels = [
      'gemini-3.1-flash-lite',
      'gemini-3.8-flash',
      'gemini-3.5-flash-lite',
    ];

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
              initialChildSize: 0.85,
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
                      'Gemini सेटिंग्स व सेव नोट्स',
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
                            'Google Gemini API Key व मॉडल',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.amberAccent,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: keyCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Gemini API Key (AIza...)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: modelCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Gemini Model (लिखकर भी डाल सकते हैं)',
                              hintText: 'gemini-3.1-flash-lite',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: geminiModels.map((m) {
                              final mStr = m.toString();
                              final selected = modelCtrl.text.trim() == mStr;
                              return ActionChip(
                                backgroundColor: selected
                                    ? Colors.green.shade800
                                    : const Color(0xFF171C19),
                                label: Text(
                                  mStr,
                                  style: const TextStyle(fontSize: 13),
                                ),
                                onPressed: () {
                                  modelCtrl.text = mStr;
                                  setSheetState(() {});
                                },
                              );
                            }).toList(),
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
                                _geminiApiKey = keyCtrl.text.trim();
                                _geminiModel = modelCtrl.text.trim().isEmpty
                                    ? 'gemini-3.1-flash-lite'
                                    : modelCtrl.text.trim();
                                await _saveGeminiSettings();
                                setState(() {});
                                if (!ctx.mounted) return;
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    content: Text('सेव हो गया: $_geminiModel'),
                                  ),
                                );
                              },
                              child: const Text('Gemini सेटिंग सेव करें'),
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
                            'सेव हुए नोट्स (${_savedNotes.length})',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.greenAccent,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (_savedNotes.isEmpty)
                            const Text(
                              'अभी कोई नोट सेव नहीं है।',
                              style: TextStyle(fontSize: 15, color: Colors.grey),
                            )
                          else
                            ...List.generate(_savedNotes.length, (i) {
                              final item = _savedNotes[i] as SavedTrickNote;
                              return ListTile(
                                title: Text(
                                  '${item.modeName} • ${item.titleText}',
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
                                        _startTypewriter(item.trickContent);
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.share),
                                      onPressed: () =>
                                          Share.share(item.trickContent),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () async {
                                        _savedNotes.removeAt(i);
                                        await _saveNotes();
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
      'शॉर्ट ट्रिक',
      'याद रखने की ट्रिक',
      'तेज़ हल',
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B0F0D),
        title: const Text(
          'पढ़ाई मास्टर',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: _isSpeaking ? 'आवाज़ रोकें' : 'पूरा पढ़कर सुनाएँ',
            icon: Icon(
              _isSpeaking ? Icons.stop_circle : Icons.volume_up,
              size: 26,
              color: _isSpeaking ? Colors.redAccent : Colors.amberAccent,
            ),
            onPressed: () {
              final target = _fullOutput.isNotEmpty
                  ? _fullOutput
                  : (_chatHistory.isNotEmpty
                      ? (_chatHistory.last as ChatTurn).text
                      : '');
              if (target.trim().isNotEmpty) {
                _speakFullText(target);
              }
            },
          ),
          IconButton(
            tooltip: 'फ़ोटो खींचें',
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
            onPressed: _isSolving ? null : _clickPhoto,
          ),
          TextButton.icon(
            onPressed: _openSettingsSheet,
            icon: const Icon(Icons.settings, size: 22, color: Colors.greenAccent),
            label: Text(
              'सेटिंग्स (${_savedNotes.length})',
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
                  onTap: _isSolving ? null : _clickPhoto,
                  child: const CircleAvatar(
                    radius: 44,
                    backgroundColor: Colors.green,
                    child: Icon(
                      Icons.camera_alt,
                      size: 44,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _isSolving
                      ? '$_geminiModel पढ़कर ट्रिक बना रहा है...'
                      : 'सवाल या कॉपी की फ़ोटो खींचो',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Gemini मॉडल: $_geminiModel • $_teachLang',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Colors.greenAccent),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: modes.map((m) {
                      final mStr = m.toString();
                      final active = _selectedMode == mStr;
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
                            setState(() => _selectedMode = mStr);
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
                    hintText: 'या यहाँ सवाल / लाइन लिखें (वैकल्पिक)',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => _playKeyCutSound(),
                  onSubmitted: (v) => _askGeminiMaster(
                    photoPath: _capturedPhotoPath,
                    typedText: v,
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
                            _askGeminiMaster(
                              photoPath: _capturedPhotoPath,
                              typedText: _questionCtrl.text,
                            );
                          },
                    child: const Text(
                      'शॉर्ट ट्रिक से समझाओ',
                      style:
                          TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_visibleOutput.isNotEmpty)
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
                        '⚡ $_selectedMode',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.amberAccent,
                        ),
                      ),
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'क्लिक करके पूरा सुनें',
                            icon: Icon(
                              _isSpeaking ? Icons.stop : Icons.record_voice_over,
                              color: Colors.amberAccent,
                            ),
                            onPressed: () => _speakFullText(
                              _fullOutput.isNotEmpty
                                  ? _fullOutput
                                  : _visibleOutput,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.share,
                              color: Colors.greenAccent,
                            ),
                            onPressed: () => Share.share(_visibleOutput),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const Divider(color: Colors.white12),
                  InkWell(
                    onTap: () => _speakFullText(
                      _fullOutput.isNotEmpty ? _fullOutput : _visibleOutput,
                    ),
                    child: Text(
                      _visibleOutput,
                      style: const TextStyle(
                        fontSize: 17,
                        height: 1.45,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _isSpeaking
                        ? '🔊 बोलकर सुना रहा है... (रोकने के लिए फिर क्लिक करें)'
                        : '💡 पूरा सुनने के लिए जवाब पर क्लिक करें',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.greenAccent,
                    ),
                  ),
                  if (_isTypingTrick)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        '⌨️ टाइप हो रहा है...',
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
                      onPressed: _saveNote,
                      icon: const Icon(Icons.bookmark_add, size: 22),
                      label: const Text(
                        'नोट सेव करो',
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
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF171C19),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.greenAccent.withOpacity(0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      '💬 Gemini चैट बॉक्स',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.greenAccent,
                      ),
                    ),
                    if (_chatHistory.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          await _tts.stop();
                          setState(() {
                            _chatHistory.clear();
                            _isSpeaking = false;
                          });
                        },
                        child: const Text('साफ़ करें'),
                      ),
                  ],
                ),
                const Text(
                  'लिखकर या माइक से बोलकर पूछें • Gemini के जवाब पर क्लिक करने पर पूरा बोलकर सुनाएगा',
                  style: TextStyle(fontSize: 12, color: Colors.white70),
                ),
                const SizedBox(height: 10),
                if (_chatHistory.isNotEmpty)
                  ...List.generate(_chatHistory.length, (idx) {
                    final turn = _chatHistory[idx] as ChatTurn;
                    final bool isUser = turn.role == 'user';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isUser
                            ? const Color(0xFF233029)
                            : const Color(0xFF1E2622),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isUser
                              ? Colors.green.withOpacity(0.4)
                              : Colors.amberAccent.withOpacity(0.3),
                        ),
                      ),
                      child: InkWell(
                        onTap: () => _speakFullText(turn.text),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  isUser ? 'आप' : 'Gemini मास्टर',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: isUser
                                        ? Colors.greenAccent
                                        : Colors.amberAccent,
                                  ),
                                ),
                                const Icon(
                                  Icons.volume_up,
                                  size: 18,
                                  color: Colors.white70,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              turn.text,
                              style: const TextStyle(
                                fontSize: 16,
                                height: 1.4,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                if (_isChatSending)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Text(
                      'Gemini जवाब लिख रहा है...',
                      style: TextStyle(fontSize: 14, color: Colors.amberAccent),
                    ),
                  ),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'बोलकर पूछें',
                      style: IconButton.styleFrom(
                        backgroundColor: _isListeningChat
                            ? Colors.redAccent
                            : const Color(0xFF243029),
                        padding: const EdgeInsets.all(12),
                      ),
                      icon: Icon(
                        _isListeningChat ? Icons.stop : Icons.mic,
                        color: Colors.white,
                      ),
                      onPressed: _toggleChatMic,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _chatInputCtrl,
                        style: const TextStyle(fontSize: 16),
                        decoration: InputDecoration(
                          hintText: _isListeningChat
                              ? 'बोलो... मैं सुन रहा हूँ'
                              : 'यहाँ लिखकर या बोलकर पूछें...',
                          border: const OutlineInputBorder(),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                        onSubmitted: _sendGeminiChat,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'भेजें',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.green,
                        padding: const EdgeInsets.all(12),
                      ),
                      icon: const Icon(Icons.send, color: Colors.white),
                      onPressed: _isChatSending
                          ? null
                          : () => _sendGeminiChat(_chatInputCtrl.text),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
