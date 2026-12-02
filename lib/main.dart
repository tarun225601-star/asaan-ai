import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AasanVisionBillApp());
}

class AasanVisionBillApp extends StatelessWidget {
  const AasanVisionBillApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'बिल बनाओ',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.green,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0F0D),
      ),
      home: const AasanVisionBillScreen(),
    );
  }
}

class BillLineItem {
  String name;
  double qty;
  String unit;
  double rate;

  BillLineItem({
    required this.name,
    required this.qty,
    required this.unit,
    required this.rate,
  });

  double get total => qty * rate;

  Map toMap() {
    return {
      'name': name,
      'qty': qty,
      'unit': unit,
      'rate': rate,
    };
  }

  factory BillLineItem.fromMap(Map map) {
    return BillLineItem(
      name: map['name'] as String? ?? 'सामान',
      qty: (map['qty'] as num? ?? 1).toDouble(),
      unit: map['unit'] as String? ?? 'किलो',
      rate: (map['rate'] as num? ?? 0).toDouble(),
    );
  }
}

class SavedBill {
  final String id;
  final String customerName;
  final bool isUdhaar;
  final List items;
  final double grandTotal;
  final String createdAtText;

  SavedBill({
    required this.id,
    required this.customerName,
    required this.isUdhaar,
    required this.items,
    required this.grandTotal,
    required this.createdAtText,
  });

  Map toMap() {
    return {
      'id': id,
      'customerName': customerName,
      'isUdhaar': isUdhaar,
      'items': items.map((e) => (e as BillLineItem).toMap()).toList(),
      'grandTotal': grandTotal,
      'createdAtText': createdAtText,
    };
  }

  factory SavedBill.fromMap(Map map) {
    final rawList = map['items'] as List? ?? [];
    final parsedItems =
        rawList.map((e) => BillLineItem.fromMap(e as Map)).toList();
    return SavedBill(
      id: map['id'] as String,
      customerName: map['customerName'] as String? ?? 'ग्राहक',
      isUdhaar: map['isUdhaar'] as bool? ?? false,
      items: parsedItems,
      grandTotal: (map['grandTotal'] as num? ?? 0).toDouble(),
      createdAtText: map['createdAtText'] as String? ?? '',
    );
  }
}

class RateListBillExtractor {
  static const Map _wordAliases = {
    'प्याज': 'pyaj',
    'प्याज़': 'pyaj',
    'onion': 'pyaj',
    'onions': 'pyaj',
    'pyaj': 'pyaj',
    'आलू': 'aloo',
    'potato': 'aloo',
    'potatoes': 'aloo',
    'aloo': 'aloo',
    'आम': 'aam',
    'mango': 'aam',
    'mangoes': 'aam',
    'aam': 'aam',
    'सेब': 'seb',
    'apple': 'seb',
    'apples': 'seb',
    'seb': 'seb',
    'केला': 'kela',
    'banana': 'kela',
    'bananas': 'kela',
    'kela': 'kela',
    'संतरा': 'santra',
    'orange': 'santra',
    'oranges': 'santra',
    'santra': 'santra',
    'अंगूर': 'angoor',
    'grapes': 'angoor',
    'grape': 'angoor',
    'angoor': 'angoor',
    'अनार': 'anar',
    'pomegranate': 'anar',
    'anar': 'anar',
    'टमाटर': 'tamatar',
    'tomato': 'tamatar',
    'tomatoes': 'tamatar',
    'tamatar': 'tamatar',
    'मिर्च': 'mirch',
    'chilli': 'mirch',
    'chili': 'mirch',
    'mirch': 'mirch',
    'धनिया': 'dhaniya',
    'coriander': 'dhaniya',
    'dhaniya': 'dhaniya',
  };

  static String _canonical(String word) {
    final clean = word.toLowerCase().trim();
    return (_wordAliases[clean] as String?) ?? clean;
  }

  static String _normalizeNumbers(String input) {
    String text = input.toLowerCase();
    const Map wordNums = {
      'एक': '1',
      'दो': '2',
      'तीन': '3',
      'चार': '4',
      'पांच': '5',
      'पाँच': '5',
      'छह': '6',
      'सात': '7',
      'आठ': '8',
      'नौ': '9',
      'दस': '10',
      'आधा': '0.5',
      'डेढ़': '1.5',
      'ढाई': '2.5',
      'one': '1',
      'two': '2',
      'three': '3',
      'four': '4',
      'five': '5',
      'six': '6',
      'seven': '7',
      'eight': '8',
      'nine': '9',
      'ten': '10',
      'half': '0.5',
    };
    wordNums.forEach((k, v) {
      text = text.replaceAll(RegExp('(^|\\s)$k(\\s|\$)'), ' $v ');
    });
    return text.trim();
  }

  static String _detectUnitNear(String windowText) {
    if (windowText.contains('दर्जन') || windowText.contains('dozen')) {
      return 'दर्जन';
    }
    if (windowText.contains('पेटी') ||
        windowText.contains('box') ||
        windowText.contains('crate')) {
      return 'पेटी';
    }
    if (windowText.contains('ग्राम') || windowText.contains('gm')) {
      return 'ग्राम';
    }
    if (windowText.contains('लीटर') || windowText.contains('liter')) {
      return 'लीटर';
    }
    if (windowText.contains('नग') || windowText.contains('पीस')) {
      return 'नग';
    }
    return 'किलो';
  }

  static Map extractFromText(String rawInput, Map savedRates) {
    final cleaned = _normalizeNumbers(rawInput);
    bool isUdhaar = cleaned.contains('उधार') ||
        cleaned.contains('बाकी') ||
        cleaned.contains('udhar') ||
        cleaned.contains('udhaar') ||
        cleaned.contains('due');

    String customerName = 'ग्राहक';
    final custMatch = RegExp(
      r'(?:ग्राहक|नाम|customer|name)\s+([a-zA-Z\u0900-\u097F]+)',
    ).firstMatch(cleaned);
    if (custMatch != null && custMatch.group(1) != null) {
      customerName = custMatch.group(1)!;
    }

    final List matches = [];
    savedRates.forEach((key, rateVal) {
      final savedName = key.toString().trim();
      final savedLower = savedName.toLowerCase();
      if (savedLower.isEmpty) return;

      final canonKey = _canonical(savedLower);
      final List variants = [savedLower];

      if (_wordAliases.containsKey(savedLower)) {
        variants.add(savedLower);
      }
      _wordAliases.forEach((aliasWord, canonTarget) {
        if (canonTarget == canonKey && !variants.contains(aliasWord)) {
          variants.add(aliasWord.toString());
        }
      });

      for (final token in variants) {
        final String tokStr = token.toString();
        int searchStart = 0;
        while (searchStart < cleaned.length) {
          final int foundIdx = cleaned.indexOf(tokStr, searchStart);
          if (foundIdx == -1) break;
          matches.add({
            'name': savedName,
            'tokenLen': tokStr.length,
            'rate': (rateVal as num).toDouble(),
            'pos': foundIdx,
          });
          searchStart = (foundIdx + tokStr.length).toInt();
        }
      }
    });

    matches.sort((a, b) {
      final int pa = ((a as Map)['pos'] as num).toInt();
      final int pb = ((b as Map)['pos'] as num).toInt();
      return pa.compareTo(pb);
    });

    final List extractedItems = [];

    for (int i = 0; i < matches.length; i++) {
      final m = matches[i] as Map;
      final String itemName = m['name'] as String;
      final int tokenLen = (m['tokenLen'] as num).toInt();
      final double savedRate = (m['rate'] as num).toDouble();
      final int pos = (m['pos'] as num).toInt();

      final int prevEnd = i == 0
          ? 0
          : (((matches[i - 1] as Map)['pos'] as num).toInt() +
              ((matches[i - 1] as Map)['tokenLen'] as num).toInt());
      final String beforeSlice = cleaned.substring(prevEnd, pos);

      final int nextStart = i + 1 < matches.length
          ? ((matches[i + 1] as Map)['pos'] as num).toInt()
          : cleaned.length;
      final String afterSlice = cleaned.substring(pos + tokenLen, nextStart);

      double qty = 1.0;
      String unit = 'किलो';

      final beforeNums =
          RegExp(r'(\d+(?:\.\d+)?)').allMatches(beforeSlice).toList();
      if (beforeNums.isNotEmpty) {
        qty = double.tryParse(beforeNums.last.group(1) ?? '1') ?? 1.0;
        unit = _detectUnitNear(beforeSlice);
      } else {
        final afterNums =
            RegExp(r'(\d+(?:\.\d+)?)').allMatches(afterSlice).toList();
        if (afterNums.isNotEmpty) {
          qty = double.tryParse(afterNums.first.group(1) ?? '1') ?? 1.0;
          unit = _detectUnitNear(afterSlice);
        }
      }

      if (qty <= 0) qty = 1.0;

      extractedItems.add(
        BillLineItem(
          name: itemName,
          qty: qty,
          unit: unit,
          rate: savedRate,
        ),
      );
    }

    return {
      'customerName': customerName,
      'isUdhaar': isUdhaar,
      'items': extractedItems,
    };
  }
}

class AasanVisionBillScreen extends StatefulWidget {
  const AasanVisionBillScreen({super.key});

  @override
  State createState() {
    return _AasanVisionBillScreenState();
  }
}

class _AasanVisionBillScreenState extends State {
  static const String _billsKey = 'aasan_vision_bills_v2';
  static const String _ratesKey = 'aasan_vision_rates_v2';
  static const String _apiKeyPref = 'aasan_vision_api_key_v2';
  static const String _modelPref = 'aasan_vision_model_v2';
  static const String _langPref = 'aasan_vision_lang_v2';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _spokenBoxCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController(text: 'ग्राहक');

  Timer? _typeTimer;
  bool _isTypingBill = false;
  bool _soundEnabled = true;
  bool _scanningPhoto = false;
  String? _capturedPhotoPath;

  String _apiKey = '';
  String _visionModel = 'gemini-3.1-flash-lite';
  String _outputLang = 'Hindi (हिन्दी)';

  bool _speechReady = false;
  bool _isListening = false;
  bool _isUdhaar = false;

  List _fullParsedItems = [];
  List _visibleBillItems = [];
  List _savedBills = [];
  Map _savedRates = {
    'आम': 120.0,
    'सेब': 150.0,
    'केला': 60.0,
    'संतरा': 80.0,
    'अंगूर': 100.0,
    'अनार': 160.0,
  };

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _typeTimer?.cancel();
    _speech.stop();
    _spokenBoxCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future _loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    _apiKey = prefs.getString(_apiKeyPref) ?? '';
    _visionModel = prefs.getString(_modelPref) ?? 'gemini-3.1-flash-lite';
    _outputLang = prefs.getString(_langPref) ?? 'Hindi (हिन्दी)';

    final rawBills = prefs.getString(_billsKey);
    if (rawBills != null && rawBills.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawBills) as List;
        _savedBills = decoded.map((e) => SavedBill.fromMap(e as Map)).toList();
      } catch (_) {}
    }

    final rawRates = prefs.getString(_ratesKey);
    if (rawRates != null && rawRates.isNotEmpty) {
      try {
        _savedRates = Map.from(jsonDecode(rawRates) as Map);
      } catch (_) {}
    }

    try {
      _speechReady = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (mounted) setState(() => _isListening = false);
          }
        },
        onError: (_) {
          if (mounted) setState(() => _isListening = false);
        },
      );
    } catch (_) {
      _speechReady = false;
    }

    if (mounted) setState(() {});
  }

  Future _saveBills() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _billsKey,
      jsonEncode(_savedBills.map((e) => (e as SavedBill).toMap()).toList()),
    );
  }

  Future _saveRates() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ratesKey, jsonEncode(_savedRates));
  }

  Future _saveVisionSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_apiKeyPref, _apiKey.trim());
    await prefs.setString(_modelPref, _visionModel.trim());
    await prefs.setString(_langPref, _outputLang);
  }

  void _playKeyCutSound() {
    if (!_soundEnabled) return;
    SystemSound.play(SystemSoundType.click);
    HapticFeedback.selectionClick();
  }

  Future _toggleMic() async {
    if (!_speechReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('माइक चालू नहीं है—नीचे बॉक्स में बोलकर या लिखकर बिल बनाओ दबाएँ।'),
        ),
      );
      return;
    }

    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      if (_spokenBoxCtrl.text.trim().isNotEmpty) {
        _startTypewriterBill(_spokenBoxCtrl.text);
      }
      return;
    }

    setState(() => _isListening = true);
    await _speech.listen(
      localeId: 'hi_IN',
      listenFor: const Duration(seconds: 40),
      pauseFor: const Duration(seconds: 5),
      onResult: (result) {
        setState(() => _spokenBoxCtrl.text = result.recognizedWords);
        if (result.finalResult) {
          setState(() => _isListening = false);
          _startTypewriterBill(result.recognizedWords);
        }
      },
    );
  }

  Future _scanBillWithVisionAI() async {
    _playKeyCutSound();
    final XFile? photo = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 80,
      maxWidth: 1280,
    );
    if (photo == null) return;

    setState(() {
      _capturedPhotoPath = photo.path;
      _scanningPhoto = true;
    });

    final cleanKey = _apiKey.trim();
    final cleanModel = _visionModel.trim().isEmpty
        ? 'gemini-3.1-flash-lite'
        : _visionModel.trim();

    if (cleanKey.isEmpty) {
      setState(() => _scanningPhoto = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'सेटिंग्स में पहले Google AI Studio (AIza...) या Groq (gsk_...) API Key डालें।',
          ),
        ),
      );
      return;
    }

    try {
      final bytes = await File(photo.path).readAsBytes();
      final b64 = base64Encode(bytes);

      final ratesSummary = _savedRates.entries
          .map((e) => '${e.key}: ₹${e.value}')
          .join(', ');

      final prompt =
          'Read this handwritten or printed shop bill image carefully. '
          'Translate and output ALL item names and units in $_outputLang. '
          'If a rate is written in the image use it; otherwise use matching rate from this rate list: [$ratesSummary]. '
          'Return ONLY valid JSON with no markdown, in this exact format: '
          '{"customerName":"ग्राहक","isUdhaar":false,"items":[{"name":"आइटम","qty":1,"unit":"किलो","rate":100}]}';

      String rawContent = '';
      final bool isGroqOrOpenAi = cleanKey.startsWith('gsk_') ||
          cleanModel.contains('/') ||
          cleanModel.startsWith('qwen');

      if (!isGroqOrOpenAi) {
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$cleanModel:generateContent?key=$cleanKey',
        );
        final response = await http.post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'contents': [
              {
                'parts': [
                  {'text': prompt},
                  {
                    'inline_data': {
                      'mime_type': 'image/jpeg',
                      'data': b64,
                    }
                  }
                ]
              }
            ],
            'generationConfig': {
              'temperature': 0.1,
            }
          }),
        );

        if (response.statusCode != 200) {
          throw Exception('Gemini API ${response.statusCode}: ${response.body}');
        }

        final decoded = jsonDecode(response.body) as Map;
        final candidates = decoded['candidates'] as List;
        final contentMap = (candidates.first as Map)['content'] as Map;
        final parts = contentMap['parts'] as List;
        rawContent = ((parts.first as Map)['text'] as String? ?? '').trim();
      } else {
        final response = await http.post(
          Uri.parse('https://api.groq.com/openai/v1/chat/completions'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $cleanKey',
          },
          body: jsonEncode({
            'model': cleanModel,
            'temperature': 0.1,
            'messages': [
              {
                'role': 'user',
                'content': [
                  {'type': 'text', 'text': prompt},
                  {
                    'type': 'image_url',
                    'image_url': {'url': 'data:image/jpeg;base64,$b64'}
                  }
                ]
              }
            ]
          }),
        );

        if (response.statusCode != 200) {
          throw Exception('Groq API ${response.statusCode}: ${response.body}');
        }

        final decoded = jsonDecode(response.body) as Map;
        final choices = decoded['choices'] as List;
        final msg = (choices.first as Map)['message'] as Map;
        rawContent = (msg['content'] as String? ?? '').trim();
      }

      rawContent = rawContent
          .replaceAll('```json', '')
          .replaceAll('```', '')
          .trim();

      final startBrace = rawContent.indexOf('{');
      final endBrace = rawContent.lastIndexOf('}');
      if (startBrace != -1 && endBrace > startBrace) {
        rawContent = rawContent.substring(startBrace, endBrace + 1);
      }

      final billJson = jsonDecode(rawContent) as Map;
      final rawItems = billJson['items'] as List? ?? [];
      final List parsedItems = [];

      for (final raw in rawItems) {
        final m = raw as Map;
        final String itemName = (m['name'] as String? ?? 'सामान').trim();
        final double qty = (m['qty'] as num? ?? 1).toDouble();
        final String unit = (m['unit'] as String? ?? 'किलो').trim();
        double rate = (m['rate'] as num? ?? 0).toDouble();

        if (rate <= 0) {
          _savedRates.forEach((k, v) {
            if (k.toString().toLowerCase() == itemName.toLowerCase()) {
              rate = (v as num).toDouble();
            }
          });
        }

        parsedItems.add(
          BillLineItem(
            name: itemName,
            qty: qty <= 0 ? 1 : qty,
            unit: unit.isEmpty ? 'किलो' : unit,
            rate: rate,
          ),
        );
      }

      if (mounted) {
        setState(() => _scanningPhoto = false);
      }

      if (parsedItems.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('फ़ोटो से आइटम समझ नहीं आए—साफ़ फ़ोटो लें।'),
          ),
        );
        return;
      }

      _spokenBoxCtrl.text = parsedItems
          .map((e) => '${(e as BillLineItem).qty} ${e.name}')
          .join(', ');

      _playItemsWithTypewriter(
        customerName: (billJson['customerName'] as String? ?? 'ग्राहक').trim(),
        isUdhaar: billJson['isUdhaar'] as bool? ?? false,
        items: parsedItems,
      );
    } catch (e) {
      if (mounted) setState(() => _scanningPhoto = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Vision AI एरर: $e')),
      );
    }
  }

  void _playItemsWithTypewriter({
    required String customerName,
    required bool isUdhaar,
    required List items,
  }) {
    _typeTimer?.cancel();
    setState(() {
      _nameCtrl.text = customerName.isEmpty ? 'ग्राहक' : customerName;
      _isUdhaar = isUdhaar;
      _fullParsedItems = items;
      _visibleBillItems = [];
      _isTypingBill = true;
    });

    int rowIdx = 0;
    _typeTimer = Timer.periodic(const Duration(milliseconds: 220), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (rowIdx < _fullParsedItems.length) {
        setState(() {
          _visibleBillItems.add(_fullParsedItems[rowIdx]);
        });
        _playKeyCutSound();
        rowIdx++;
      } else {
        timer.cancel();
        _playKeyCutSound();
        setState(() => _isTypingBill = false);
      }
    });
  }

  void _startTypewriterBill(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return;

    final parsed = RateListBillExtractor.extractFromText(clean, _savedRates);
    final found = parsed['items'] as List;

    if (found.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('लिस्ट का आइटम नहीं मिला—सेटिंग्स से हिंदी या इंग्लिश में आइटम जोड़ें।'),
        ),
      );
      return;
    }

    _playItemsWithTypewriter(
      customerName: parsed['customerName'] as String,
      isUdhaar: parsed['isUdhaar'] as bool,
      items: found,
    );
  }

  double get _visibleGrandTotal {
    double sum = 0;
    for (final it in _visibleBillItems) {
      sum += (it as BillLineItem).total;
    }
    return sum;
  }

  String _formatReceipt(SavedBill bill) {
    final sb = StringBuffer();
    sb.writeln('🧾 *बिल*');
    sb.writeln('नाम: ${bill.customerName}');
    sb.writeln('हिसाब: ${bill.isUdhaar ? "उधार" : "नकद"}');
    sb.writeln('आइटम नेम | मात्रा | रेट | प्राइस');
    sb.writeln('------------------------------');
    for (int i = 0; i < bill.items.length; i++) {
      final it = bill.items[i] as BillLineItem;
      sb.writeln(
        '${it.name} | ${it.qty} ${it.unit} | ₹${it.rate.toStringAsFixed(0)} | ₹${it.total.toStringAsFixed(0)}',
      );
    }
    sb.writeln('------------------------------');
    sb.writeln('*टोटल: ₹${bill.grandTotal.toStringAsFixed(0)}*');
    return sb.toString();
  }

  Future _saveBillNow() async {
    if (_visibleBillItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('पहले बिल बनाएं।')),
      );
      return;
    }

    _typeTimer?.cancel();
    final name =
        _nameCtrl.text.trim().isEmpty ? 'ग्राहक' : _nameCtrl.text.trim();
    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final bill = SavedBill(
      id: '${now.millisecondsSinceEpoch}',
      customerName: name,
      isUdhaar: _isUdhaar,
      items: List.from(_visibleBillItems),
      grandTotal: _visibleGrandTotal,
      createdAtText: stamp,
    );

    _playKeyCutSound();
    setState(() {
      _savedBills.insert(0, bill);
      _visibleBillItems.clear();
      _fullParsedItems.clear();
      _isTypingBill = false;
      _spokenBoxCtrl.clear();
      _capturedPhotoPath = null;
      _isUdhaar = false;
    });

    await _saveBills();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$name का ₹${bill.grandTotal.toStringAsFixed(0)} का बिल सेव हो गया!',
        ),
      ),
    );
  }

  void _openSimpleSettingsSheet() {
    final itemCtrl = TextEditingController();
    final rateCtrl = TextEditingController();
    final apiKeyCtrl = TextEditingController(text: _apiKey);
    final modelCtrl = TextEditingController(text: _visionModel);

    const List activeModels = [
      'gemini-3.1-flash-lite',
      'gemini-3.8-flash',
      'gemini-3.5-flash-lite',
      'qwen/qwen3.8-27b',
    ];

    const List langs = [
      'Hindi (हिन्दी)',
      'English',
      'Hinglish',
      'Punjabi (ਪੰਜਾਬੀ)',
      'Gujarati (ગુજરાતી)',
      'Marathi (मराठी)',
      'Bengali (বাংলা)',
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
            final Map nameUdhaar = {};
            final Map nameTotal = {};
            double allUdhaar = 0;

            for (final b in _savedBills) {
              final sb = b as SavedBill;
              nameTotal[sb.customerName] =
                  ((nameTotal[sb.customerName] as double?) ?? 0) +
                      sb.grandTotal;
              if (sb.isUdhaar) {
                nameUdhaar[sb.customerName] =
                    ((nameUdhaar[sb.customerName] as double?) ?? 0) +
                        sb.grandTotal;
                allUdhaar += sb.grandTotal;
              }
            }

            final rateKeys = _savedRates.keys.toList();
            final names = nameTotal.keys.toList();

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.88,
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
                      'सेटिंग्स • मॉडल, भाषा, लिस्ट व उधारी',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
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
                            'फ़ोटो बिल AI (Gemini 3.1 Flash-Lite / Groq)',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.amberAccent,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: apiKeyCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'API Key (AIza... या gsk_...)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: modelCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Model ID (लिखकर भी डाल सकते हैं)',
                              hintText: 'gemini-3.1-flash-lite',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'चालू मॉडल (टच करके चुनें):',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.greenAccent,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: activeModels.map((m) {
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
                            value: langs.contains(_outputLang)
                                ? _outputLang
                                : langs.first,
                            decoration: const InputDecoration(
                              labelText: 'बिल की भाषा (Output Language)',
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
                                setState(() => _outputLang = val.toString());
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
                                _visionModel = modelCtrl.text.trim().isEmpty
                                    ? 'gemini-3.1-flash-lite'
                                    : modelCtrl.text.trim();
                                await _saveVisionSettings();
                                setState(() {});
                                if (!ctx.mounted) return;
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'सेव हो गया: $_visionModel ($_outputLang)',
                                    ),
                                  ),
                                );
                              },
                              child: const Text('AI व भाषा सेटिंग सेव करें'),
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
                    const SizedBox(height: 10),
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
                            'सामान व रेट (हिंदी या इंग्लिश में जोड़ें)',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: Colors.greenAccent,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: itemCtrl,
                                  style: const TextStyle(fontSize: 16),
                                  decoration: const InputDecoration(
                                    hintText: 'प्याज या onion',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 86,
                                child: TextField(
                                  controller: rateCtrl,
                                  keyboardType: TextInputType.number,
                                  style: const TextStyle(fontSize: 16),
                                  decoration: const InputDecoration(
                                    hintText: 'रेट ₹',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed: () async {
                                  final k = itemCtrl.text.trim();
                                  final v =
                                      double.tryParse(rateCtrl.text.trim());
                                  if (k.isNotEmpty && v != null && v > 0) {
                                    _savedRates[k] = v;
                                    itemCtrl.clear();
                                    rateCtrl.clear();
                                    await _saveRates();
                                    setSheetState(() {});
                                    setState(() {});
                                  }
                                },
                                child: const Text(
                                  'जोड़ें',
                                  style: TextStyle(fontSize: 16),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ...rateKeys.map((k) {
                            return ListTile(
                              title: Text(
                                '$k',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '₹${_savedRates[k]}',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.greenAccent,
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      _savedRates.remove(k);
                                      await _saveRates();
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
                    const SizedBox(height: 14),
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
                            'नाम से उधारी (कुल: ₹${allUdhaar.toStringAsFixed(0)})',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.amberAccent,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (names.isEmpty)
                            const Text(
                              'अभी कोई नाम नहीं है।',
                              style: TextStyle(fontSize: 15, color: Colors.grey),
                            )
                          else
                            ...names.map((n) {
                              final due = (nameUdhaar[n] as double?) ?? 0;
                              final tot = (nameTotal[n] as double?) ?? 0;
                              return ListTile(
                                title: Text(
                                  '$n',
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                subtitle: Text(
                                  'कुल: ₹${tot.toStringAsFixed(0)}',
                                  style: const TextStyle(fontSize: 14),
                                ),
                                trailing: Text(
                                  due > 0
                                      ? 'उधार ₹${due.toStringAsFixed(0)}'
                                      : 'क्लियर',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                    color: due > 0
                                        ? Colors.amberAccent
                                        : Colors.greenAccent,
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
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
                            'सेव हुए बिल (${_savedBills.length} बिल)',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.greenAccent,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (_savedBills.isEmpty)
                            const Text(
                              'कोई बिल सेव नहीं है।',
                              style: TextStyle(fontSize: 15, color: Colors.grey),
                            )
                          else
                            ...List.generate(_savedBills.length, (i) {
                              final bill = _savedBills[i] as SavedBill;
                              return ListTile(
                                title: Text(
                                  '${bill.customerName} • ₹${bill.grandTotal.toStringAsFixed(0)}',
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                subtitle: Text(
                                  '${bill.isUdhaar ? "उधार" : "नकद"} • ${bill.items.length} आइटम • ${bill.createdAtText}',
                                  style: const TextStyle(fontSize: 13),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.share),
                                      onPressed: () =>
                                          Share.share(_formatReceipt(bill)),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () async {
                                        _savedBills.removeAt(i);
                                        await _saveBills();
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
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B0F0D),
        title: const Text(
          'बिल बनाओ',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'पेन बिल फ़ोटो स्कैन',
            icon: _scanningPhoto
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
            onPressed: _scanningPhoto ? null : _scanBillWithVisionAI,
          ),
          IconButton(
            tooltip: 'कट-कट आवाज़ चालू/बंद',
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
            onPressed: _openSimpleSettingsSheet,
            icon: const Icon(Icons.settings, size: 22, color: Colors.greenAccent),
            label: Text(
              'सेटिंग्स (${_savedBills.length})',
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
              border: Border.all(
                color: _isListening ? Colors.redAccent : Colors.green,
                width: 2,
              ),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: () {
                        _playKeyCutSound();
                        _toggleMic();
                      },
                      child: CircleAvatar(
                        radius: 44,
                        backgroundColor:
                            _isListening ? Colors.redAccent : Colors.green,
                        child: Icon(
                          _isListening ? Icons.stop : Icons.mic,
                          size: 44,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 22),
                    GestureDetector(
                      onTap: _scanningPhoto ? null : _scanBillWithVisionAI,
                      child: const CircleAvatar(
                        radius: 40,
                        backgroundColor: Color(0xFF28362E),
                        child: Icon(
                          Icons.camera_alt,
                          size: 38,
                          color: Colors.amberAccent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  _scanningPhoto
                      ? '$_visionModel फ़ोटो पढ़ रहा है...'
                      : _isListening
                          ? 'बोलो... मैं सुन रहा हूँ'
                          : 'बोलो या पेन बिल की फ़ोटो खींचो',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'मॉडल: $_visionModel • भाषा: $_outputLang',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Colors.greenAccent),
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
                          height: 170,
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
                  controller: _spokenBoxCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    hintText: 'बोला या फ़ोटो से पढ़ा हुआ वाक्य',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => _playKeyCutSound(),
                  onSubmitted: _startTypewriterBill,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: () {
                      _playKeyCutSound();
                      _startTypewriterBill(_spokenBoxCtrl.text);
                    },
                    child: const Text(
                      'बिल बनाओ',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_visibleBillItems.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF171C19),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.green.withOpacity(0.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _nameCtrl,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'नाम',
                            labelStyle: TextStyle(fontSize: 15),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      ChoiceChip(
                        label: Text(
                          _isUdhaar ? 'उधार' : 'नकद',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        selected: _isUdhaar,
                        selectedColor: Colors.amber.shade800,
                        onSelected: (v) {
                          _playKeyCutSound();
                          setState(() => _isUdhaar = v);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF222B26),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Text(
                            'आइटम नेम',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.greenAccent,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'मात्रा',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.greenAccent,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'रेट',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.greenAccent,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'प्राइस',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.greenAccent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...List.generate(_visibleBillItems.length, (idx) {
                    final it = _visibleBillItems[idx] as BillLineItem;
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 6,
                      ),
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: Colors.white12),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Text(
                              it.name,
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              '${it.qty} ${it.unit}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 16,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              '₹${it.rate.toStringAsFixed(0)}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 16,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              '₹${it.total.toStringAsFixed(0)}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                                color: Colors.greenAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  if (_isTypingBill)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        '⌨️ बिल टाइप हो रहा है...',
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.amberAccent,
                        ),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F2B24),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'टोटल',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '₹${_visibleGrandTotal.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            color: Colors.greenAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green,
                      ),
                      onPressed: _saveBillNow,
                      icon: const Icon(Icons.check_circle, size: 24),
                      label: const Text(
                        'बिल सेव करो',
                        style: TextStyle(
                          fontSize: 20,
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
