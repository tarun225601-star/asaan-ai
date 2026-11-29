import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SamajhAayaApp());
}

class SamajhAayaApp extends StatelessWidget {
  const SamajhAayaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SamajhAaya',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.indigo,
        scaffoldBackgroundColor: const Color(0xFFF6F7FB),
      ),
      home: const SamajhAayaHome(),
    );
  }
}

class FeedItem {
  final String role; // 'user' | 'assistant' | 'system'
  final String title;
  final String body;
  final File? imageFile;
  final bool passed;

  FeedItem({
    required this.role,
    required this.title,
    required this.body,
    this.imageFile,
    this.passed = false,
  });
}

class SamajhAayaHome extends StatefulWidget {
  const SamajhAayaHome({super.key});

  @override
  State<SamajhAayaHome> createState() => _SamajhAayaHomeState();
}

class _SamajhAayaHomeState extends State<SamajhAayaHome> {
  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _tts = FlutterTts();
  final _stt = SpeechToText();
  final _picker = ImagePicker();

  static const int _totalPapers = 50;
  static const int _maxQuestionsInSet = 100;

  static const Map<String, List<String>> _courses = {
    'दिल्ली पुलिस (Delhi Police)': [
      'सामान्य ज्ञान व करंट अफेयर्स',
      'तर्कशक्ति / रीजनिंग',
      'संख्यात्मक योग्यता / गणित',
      'कंप्यूटर फंडामेंटल',
      'संविधान, इतिहास व भूगोल',
    ],
    'यूपी पुलिस (UP Police)': [
      'सामान्य ज्ञान व सामान्य विज्ञान',
      'संख्यात्मक व मानसिक योग्यता (गणित)',
      'मानसिक अभिरुचि, बुद्धिलब्धि व तार्किक क्षमता',
      'सामान्य हिन्दी',
      'यूपी विशेष व करंट अफेयर्स',
    ],
    'SSC GD / Constable': [
      'सामान्य ज्ञान व सामान्य विज्ञान',
      'प्रारंभिक गणित',
      'तर्कशक्ति / रीजनिंग',
      'हिंदी व्याकरण',
      'अंग्रेजी शब्दावली व बोध',
    ],
    'सामान्य प्रतियोगी परीक्षा': [
      'सामान्य अध्ययन',
      'अंकगणित व संख्या पद्धति',
      'रीजनिंग',
      'सामान्य विज्ञान व करंट अफेयर्स',
      'भाषा व बोध',
    ],
  };

  final List<FeedItem> _feed = [];
  final List<String> _usedQuestions = [];

  String _course = 'दिल्ली पुलिस (Delhi Police)';
  String _lang = 'हिन्दी';
  String _apiKey = '';
  double _rate = 0.45;
  bool _listening = false;
  bool _busy = false;
  String _status = '';

  int _paperNo = 1; // 1 से 50
  int _qNo = 1; // 1 से 100
  int _timerSec = 3600;
  int _leftSec = 3600;
  int _testScore = 0;
  int _testTotal = 0;

  // 'learn' | 'test'
  String _mode = 'learn';
  String _currentQuestion = '';
  String _currentSolution = '';
  String _currentAnswer = '';
  bool _awaitingTestAnswer = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _loadAndStart();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    _tts.stop();
    super.dispose();
  }

  List<String> get _subjects =>
      _courses[_course] ?? _courses['सामान्य प्रतियोगी परीक्षा']!;

  // 100 सवालों को कोर्स के सभी विषयों में बराबर बाँटना (जैसे 5 विषय -> हर विषय के 20 सवाल)
  int get _activeSubjectIndex {
    final count = _subjects.length;
    final perSubject = (_maxQuestionsInSet / count).ceil().clamp(1, _maxQuestionsInSet);
    return ((_qNo - 1) ~/ perSubject).clamp(0, count - 1);
  }

  String get _currentSubject => _subjects[_activeSubjectIndex];

  String get _clockText {
    final h = _leftSec ~/ 3600;
    final m = (_leftSec % 3600) ~/ 60;
    final s = _leftSec % 60;
    return h > 0
        ? '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
        : '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String get _stageSummary {
    if (_mode == 'test') {
      final pct = _testTotal > 0 ? ((_testScore * 100) / _testTotal).toStringAsFixed(0) : '0';
      return 'पेपर $_paperNo/$_totalPapers • टेस्ट नंबर: $_testScore/$_testTotal ($pct%) • $_clockText';
    }
    return 'पेपर $_paperNo/$_totalPapers • विषय ${_activeSubjectIndex + 1}/${_subjects.length}: $_currentSubject • सवाल $_qNo/$_maxQuestionsInSet • $_clockText';
  }

  Future<void> _loadAndStart() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _apiKey = p.getString('api_key') ?? '';
      _course = p.getString('course') ?? 'दिल्ली पुलिस (Delhi Police)';
      if (!_courses.containsKey(_course)) _course = 'दिल्ली पुलिस (Delhi Police)';
      _lang = p.getString('lang') ?? 'हिन्दी';
      _rate = p.getDouble('rate') ?? 0.45;
      _paperNo = (p.getInt('paper_no') ?? 1).clamp(1, _totalPapers);
      _qNo = (p.getInt('q_no') ?? 1).clamp(1, _maxQuestionsInSet);
      _timerSec = p.getInt('timer_sec') ?? 3600;
      _leftSec = p.getInt('left_sec') ?? _timerSec;
      _testScore = p.getInt('test_score') ?? 0;
      _testTotal = p.getInt('test_total') ?? 0;
      _mode = p.getString('mode') ?? 'learn';
      _currentQuestion = p.getString('cur_q') ?? '';
      _currentSolution = p.getString('cur_sol') ?? '';
      _currentAnswer = p.getString('cur_ans') ?? '';
      _awaitingTestAnswer = p.getBool('wait_test') ?? false;
      _usedQuestions.clear();
      _usedQuestions.addAll(p.getStringList('used_q') ?? []);
    });

    await _tts.setLanguage(_lang == 'English' ? 'en-IN' : 'hi-IN');
    await _tts.setSpeechRate(_rate);

    if (_feed.isEmpty) {
      await _loadQuestion(resetClock: true);
    } else {
      _startClock();
    }
  }

  Future<void> _saveState() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('api_key', _apiKey);
    await p.setString('course', _course);
    await p.setString('lang', _lang);
    await p.setDouble('rate', _rate);
    await p.setInt('paper_no', _paperNo);
    await p.setInt('q_no', _qNo);
    await p.setInt('timer_sec', _timerSec);
    await p.setInt('left_sec', _leftSec);
    await p.setInt('test_score', _testScore);
    await p.setInt('test_total', _testTotal);
    await p.setString('mode', _mode);
    await p.setString('cur_q', _currentQuestion);
    await p.setString('cur_sol', _currentSolution);
    await p.setString('cur_ans', _currentAnswer);
    await p.setBool('wait_test', _awaitingTestAnswer);
    await p.setStringList('used_q', _usedQuestions.take(150).toList());
  }

  void _startClock() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (!mounted) return;
      if (_leftSec > 1) {
        setState(() => _leftSec -= 1);
      } else {
        t.cancel();
        await _onClockExpired();
      }
    });
  }

  Future<void> _onClockExpired() async {
    final count = _subjects.length;
    final perSubject = (_maxQuestionsInSet / count).ceil().clamp(1, _maxQuestionsInSet);
    setState(() {
      if (_activeSubjectIndex < count - 1) {
        final done = _currentSubject;
        _qNo = ((_activeSubjectIndex + 1) * perSubject + 1).clamp(1, _maxQuestionsInSet);
        _mode = 'learn';
        _awaitingTestAnswer = false;
        _leftSec = _timerSec;
        _feed.add(
          FeedItem(
            role: 'system',
            title: '$done का समय पूरा -> $_currentSubject शुरू',
            body: 'अब विषय "${_currentSubject}" (सवाल #$_qNo) और टाइमर ($_clockText) शुरू हो गया है।',
          ),
        );
      } else {
        _qNo = 1;
        _mode = 'learn';
        _awaitingTestAnswer = false;
        _leftSec = _timerSec;
        _feed.add(
          FeedItem(
            role: 'system',
            title: 'सभी विषयों का समय चक्र पूरा',
            body: 'पहले विषय से नया अभ्यास चक्र शुरू हो रहा है।',
          ),
        );
      }
    });
    await _saveState();
    _scrollEnd();
    await _loadQuestion(resetClock: false);
    _startClock();
  }

  String _cleanText(String s) => s
      .replaceAll(RegExp(r'\*\*|##|---|>'), '')
      .replaceAll(r'$', '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  String _rules() {
    final langLine = _lang == 'English'
        ? 'Explain step by step in simple, encouraging English.'
        : 'बच्चे को एक अनुभवी, शांत और मददगार गुरु की तरह आसान हिन्दी में स्टेप-बाय-स्टेप समझाओ।';
    final avoid = _usedQuestions.isEmpty
        ? 'कोई नहीं'
        : _usedQuestions.skip((_usedQuestions.length - 25).clamp(0, _usedQuestions.length)).join(' | ');
    return '''
$langLine
सख्त नियम:
1. जवाब लिखने से पहले मन में पूरा गणित, तर्क और उत्तर पक्का कर लो। संख्याओं की गणना बिल्कुल गलत न हो।
2. बीच में खुद को काटते हुए गलत संख्याएँ मत बदलो। "माफ करना", "रुकिए दोबारा जोड़ते हैं" या रूखी/अपमानजनक भाषा बिल्कुल मत लिखो।
3. गणित और रीजनिंग में शॉर्ट ट्रिक और आसान कदम बताओ। GK/GS/संविधान/कंप्यूटर/भाषा में याद रखने की आसान ट्रिक/तथ्य बताओ।
4. पहले पूछे गए इन प्रश्नों को मत दोहराओ, हर बार अलग परीक्षा प्रश्न बनाओ: $avoid
5. Markdown (**, ##, ---, >) और LaTeX (\$) बिल्कुल मत लिखो।
''';
  }

  Future<String> _callGemini(String prompt, {File? img}) async {
    if (_apiKey.trim().isEmpty) {
      throw Exception('ऊपर सेटिंग्स (गियर आइकन) में अपनी Gemini API Key सेव करें।');
    }

    const models = ['gemini-2.5-flash', 'gemini-2.5-flash-lite', 'gemini-3.5-flash-lite'];
    final imgPart = img != null
        ? ',{"inline_data":{"mime_type":"image/jpeg","data":"${base64Encode(await img.readAsBytes())}"}}'
        : '';
    final body = '{"contents":[{"parts":[{"text":${jsonEncode(prompt)}}$imgPart]}]}';
    var lastErr = 'जवाब प्राप्त नहीं हो सका।';

    for (final m in models) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$m:generateContent',
      );
      // अधिकतम 2 प्रयास (कोई अनंत लूप नहीं)
      for (int attempt = 1; attempt <= 2; attempt++) {
        try {
          final res = await http
              .post(
                uri,
                headers: {
                  'Content-Type': 'application/json',
                  'x-goog-api-key': _apiKey.trim(),
                },
                body: body,
              )
              .timeout(const Duration(seconds: 30));

          if (res.statusCode == 200) {
            final data = jsonDecode(res.body) as Map<String, dynamic>;
            final cands = data['candidates'] as List<dynamic>? ?? [];
            if (cands.isNotEmpty) {
              final parts = (cands.first['content'] as Map<String, dynamic>? ?? {})['parts']
                      as List<dynamic>? ??
                  [];
              final txt = parts
                  .map((p) => (p as Map<String, dynamic>)['text']?.toString() ?? '')
                  .join('\n')
                  .trim();
              if (txt.isNotEmpty) return _cleanText(txt);
            }
          } else {
            lastErr = '$m स्थिति ${res.statusCode}';
          }
        } on TimeoutException {
          lastErr = 'समय सीमा समाप्त ($m)';
        } catch (e) {
          lastErr = e.toString();
        }
      }
    }
    throw Exception(lastErr);
  }

  Future<void> _loadQuestion({bool resetClock = false}) async {
    if (_busy) return;
    if (resetClock) {
      _leftSec = _timerSec;
      _startClock();
    }

    setState(() {
      _mode = 'learn';
      _awaitingTestAnswer = false;
      _busy = true;
      _status = 'पेपर $_paperNo/$_totalPapers • $_currentSubject • सवाल $_qNo/$_maxQuestionsInSet...';
    });

    try {
      final prompt = '''
${_rules()}
कोर्स: $_course
प्रैक्टिस पेपर: $_paperNo / $_totalPapers
सभी विषय (${_subjects.length}): ${_subjects.join(', ')}
वर्तमान विषय (सवाल $_qNo/$_maxQuestionsInSet के हिसाब से): $_currentSubject

सिर्फ वर्तमान विषय "$_currentSubject" का 1 परीक्षा सवाल और उसका स्टेप-बाय-स्टेप हल इस तरह लिखो:
विषय: $_currentSubject
सवाल: [यहाँ प्रश्न लिखें]
स्टेप-बाय-स्टेप हल: [आसान चरणों में हल लिखें]
शॉर्ट ट्रिक / याद रखने की ट्रिक: [परीक्षा की ट्रिक लिखें]
पक्का उत्तर: [अंतिम उत्तर लिखें]
''';
      final out = await _callGemini(prompt);
      final qMatch = RegExp(r'सवाल:\s*(.*)').firstMatch(out);
      final aMatch = RegExp(r'पक्का उत्तर:\s*(.*)').firstMatch(out);
      final qStr = qMatch?.group(1)?.trim() ?? out;
      final ansStr = aMatch?.group(1)?.trim() ?? '';

      _usedQuestions.add(qStr.length > 65 ? qStr.substring(0, 65) : qStr);

      setState(() {
        _currentQuestion = qStr;
        _currentSolution = out;
        _currentAnswer = ansStr;
        _feed.add(
          FeedItem(
            role: 'assistant',
            title: 'पेपर $_paperNo/$_totalPapers • $_currentSubject • सवाल $_qNo/$_maxQuestionsInSet',
            body: out,
          ),
        );
      });
      await _saveState();
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
        });
      }
      _scrollEnd();
    }
  }

  Future<void> _onNextPressed() async {
    if (_busy) return;
    if (_qNo < _maxQuestionsInSet) {
      final prevSubj = _currentSubject;
      setState(() {
        _qNo += 1;
        _mode = 'learn';
        _awaitingTestAnswer = false;
      });
      if (_currentSubject != prevSubj) {
        _feed.add(
          FeedItem(
            role: 'system',
            title: 'अब नया विषय शुरू: $_currentSubject',
            body: '100 सवालों के क्रम में अब "$_currentSubject" के सवाल चलेंगे।',
          ),
        );
      }
      await _saveState();
      await _loadQuestion(resetClock: false);
    } else {
      await _startSameTypeTest(resetScore: true);
    }
  }

  Future<void> _explainFromRoot() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'बुनियादी टॉपिक (जड़) से आसान तरीका तैयार हो रहा है...';
    });

    try {
      final prompt = '''
${_rules()}
कोर्स: $_course
विषय: $_currentSubject
अटका हुआ सवाल: $_currentQuestion
पिछला हल: ${_currentSolution.length > 700 ? _currentSolution.substring(0, 700) : _currentSolution}

बच्चे को यह सवाल समझ नहीं आया है।
इसे जड़ से समझाओ:
1. जड़ / पुराना बुनियादी नियम: सबसे पहले वाली बुनियादी बात/नियम शुरुआत से समझाओ।
2. आसान उदाहरण: सरल उदाहरण से समझाओ।
3. दोबारा उसी सवाल का हल: आसान कदमों में हल दिखाओ।
''';
      final exp = await _callGemini(prompt);
      setState(() {
        _feed.add(
          FeedItem(
            role: 'assistant',
            title: 'जड़ से आसान समझ • $_currentSubject (सवाल $_qNo/$_maxQuestionsInSet)',
            body: exp,
          ),
        );
      });
      await _saveState();
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
        });
      }
      _scrollEnd();
    }
  }

  Future<void> _startSameTypeTest({bool resetScore = false}) async {
    if (_busy) return;
    if (resetScore) {
      _testScore = 0;
      _testTotal = 0;
    }

    setState(() {
      _mode = 'test';
      _awaitingTestAnswer = true;
      _busy = true;
      _status = 'उसी टाइप का टेस्ट प्रश्न तैयार हो रहा है...';
    });

    try {
      final prompt = '''
${_rules()}
कोर्स: $_course
पेपर: $_paperNo/$_totalPapers
विषय: $_currentSubject
अभ्यास सवाल व ट्रिक संदर्भ: $_currentQuestion | $_currentAnswer

अब तक पढ़े गए सवालों के टाइप का 1 नया टेस्ट प्रश्न पूछो ताकि बच्चे के नंबर और समझ का पता लग सके।
उत्तर या हल साथ में मत लिखो। नीचे लिखो:
टेस्ट प्रश्न: [यहाँ प्रश्न लिखें]
जांच उत्तर: [यहाँ सही उत्तर लिखें]
''';
      final raw = await _callGemini(prompt);
      final qMatch = RegExp(r'टेस्ट प्रश्न:\s*([\s\S]*?)(?=जांच उत्तर|$)').firstMatch(raw);
      final aMatch = RegExp(r'जांच उत्तर:\s*([\s\S]*)').firstMatch(raw);

      final qOnly = (qMatch?.group(1) ?? raw).trim();
      final ansOnly = (aMatch?.group(1) ?? '').trim();

      setState(() {
        _currentQuestion = qOnly;
        _currentAnswer = ansOnly;
        _feed.add(
          FeedItem(
            role: 'assistant',
            title: 'उसी टाइप का टेस्ट • स्कोर: $_testScore/$_testTotal',
            body: qOnly,
          ),
        );
      });
      await _saveState();
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
        });
      }
      _scrollEnd();
    }
  }

  Future<void> _handleInput(String text, {File? img}) async {
    final t = text.trim();
    if ((t.isEmpty && img == null) || _busy) return;
    _msgCtrl.clear();

    setState(() {
      _busy = true;
      _status = 'जाँच हो रही है...';
      _feed.add(
        FeedItem(
          role: 'user',
          title: 'आपका उत्तर / सवाल',
          body: t.isNotEmpty ? t : 'छवि भेजी गई',
          imageFile: img,
        ),
      );
    });
    _scrollEnd();

    try {
      if (_mode == 'test' && _awaitingTestAnswer) {
        final lower = t.toLowerCase();
        if (lower == 'next' || lower == 'skip' || t == 'आगे' || t == 'पता नहीं' || t == 'नहीं पता') {
          setState(() {
            _testTotal += 1;
            _feed.add(
              FeedItem(
                role: 'assistant',
                title: 'टेस्ट नंबर: $_testScore/$_testTotal (उत्तर नहीं दिया)',
                body: 'सिर्फ "next" लिखने से नंबर नहीं मिलते। इस प्रश्न का उत्तर लिखें या "जड़ से समझाओ" से सीखें:\n\n$_currentQuestion',
              ),
            );
          });
          await _saveState();
          return;
        }

        final checkPrompt = '''
${_rules()}
टेस्ट प्रश्न: $_currentQuestion
सही उत्तर: $_currentAnswer
छात्र का उत्तर: $t

जांचें कि छात्र का उत्तर सही है या गलत।
पहली लाइन में लिखें:
RESULT: CORRECT या RESULT: WRONG

फिर नीचे लिखें:
1. सही उत्तर और शॉर्ट ट्रिक हल
2. बच्चे को क्या समझ आया और कहाँ सुधार करें
''';
        final rawCheck = await _callGemini(checkPrompt, img: img);
        final isCorrect = rawCheck.contains('RESULT: CORRECT') && !rawCheck.contains('RESULT: WRONG');
        final cleanBody = rawCheck
            .replaceAll('RESULT: CORRECT', 'परिणाम: सही उत्तर (+1 नंबर) ✓')
            .replaceAll('RESULT: WRONG', 'परिणाम: गलत उत्तर (0 नंबर) • ट्रिक से सीखें')
            .trim();

        setState(() {
          _testTotal += 1;
          if (isCorrect) _testScore += 1;
          _feed.add(
            FeedItem(
              role: 'assistant',
              title: 'टेस्ट नंबर: $_testScore/$_testTotal',
              body: cleanBody,
              passed: isCorrect,
            ),
          );
        });
        await _saveState();
        return;
      }

      final replyPrompt = '''
${_rules()}
कोर्स: $_course
पेपर: $_paperNo/$_totalPapers • विषय: $_currentSubject • सवाल $_qNo/$_maxQuestionsInSet
मौजूदा सवाल: $_currentQuestion
छात्र का संदेश: $t

बच्चे के सवाल या बात का स्पष्ट, सरल और मददगार उत्तर दें।
''';
      final reply = await _callGemini(replyPrompt, img: img);
      setState(() {
        _feed.add(
          FeedItem(
            role: 'assistant',
            title: 'गुरु मार्गदर्शन • $_currentSubject',
            body: reply,
          ),
        );
      });
      await _saveState();
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
        });
      }
      _scrollEnd();
    }
  }

  Future<void> _pick(ImageSource src) async {
    final f = await _picker.pickImage(source: src, imageQuality: 80);
    if (f != null) await _handleInput(_msgCtrl.text, img: File(f.path));
  }

  Future<void> _voice() async {
    if (_listening) {
      await _stt.stop();
      setState(() => _listening = false);
      return;
    }
    if (!await _stt.initialize()) {
      _snack('माइक्रोफोन उपलब्ध नहीं है।');
      return;
    }
    setState(() => _listening = true);
    await _stt.listen(
      localeId: _lang == 'English' ? 'en_IN' : 'hi_IN',
      onResult: (r) {
        if (r.recognizedWords.isNotEmpty) {
          _msgCtrl.text = r.recognizedWords;
          _msgCtrl.selection = TextSelection.fromPosition(
            TextPosition(offset: _msgCtrl.text.length),
          );
        }
        if (r.finalResult) setState(() => _listening = false);
      },
    );
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  void _scrollEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 140,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _openPlans() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('प्लान व सक्सेस प्लेज'),
        content: const Text(
          '• 100 सवाल सभी विषयों में बँटे (नेक्स्ट बटन + जड़ से समझ)\n'
          '• उसी टाइप का टेस्ट व नंबर/स्कोर रिपोर्ट\n'
          '• 10 दिन फ्री ट्रायल व सक्सेस प्लेज (₹10,000)',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ठीक है')),
        ],
      ),
    );
  }

  void _openSettings() {
    final keyCtrl = TextEditingController(text: _apiKey);
    var c = _course;
    var l = _lang;
    var r = _rate;
    var mins = (_timerSec ~/ 60).clamp(1, 180);
    var pNo = _paperNo;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLoc) => AlertDialog(
          title: const Text('कोर्स, पेपर, टाइमर व सेटिंग्स'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: c,
                  decoration: const InputDecoration(labelText: 'कोर्स चुनें'),
                  items: _courses.keys.map((k) => DropdownMenuItem(value: k, child: Text(k))).toList(),
                  onChanged: (v) {
                    if (v != null) setLoc(() => c = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  value: pNo,
                  decoration: const InputDecoration(labelText: 'प्रैक्टिस पेपर नंबर (1-50)'),
                  items: List.generate(
                    _totalPapers,
                    (idx) => DropdownMenuItem(value: idx + 1, child: Text('पेपर ${idx + 1} / $_totalPapers')),
                  ),
                  onChanged: (v) {
                    if (v != null) setLoc(() => pNo = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  value: mins,
                  decoration: const InputDecoration(labelText: 'विषय टाइमर (मिनट)'),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('1 मिनट')),
                    DropdownMenuItem(value: 5, child: Text('5 मिनट')),
                    DropdownMenuItem(value: 30, child: Text('30 मिनट')),
                    DropdownMenuItem(value: 60, child: Text('60 मिनट (1 घंटा)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setLoc(() => mins = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: l,
                  decoration: const InputDecoration(labelText: 'भाषा'),
                  items: const [
                    DropdownMenuItem(value: 'हिन्दी', child: Text('हिन्दी')),
                    DropdownMenuItem(value: 'English', child: Text('English')),
                  ],
                  onChanged: (v) {
                    if (v != null) setLoc(() => l = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: keyCtrl,
                  decoration: const InputDecoration(labelText: 'Gemini API Key'),
                ),
                const SizedBox(height: 10),
                Text('आवाज़ गति: ${r.toStringAsFixed(2)}x'),
                Slider(min: 0.25, max: 0.85, value: r, onChanged: (v) => setLoc(() => r = v)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द')),
            FilledButton(
              onPressed: () async {
                setState(() {
                  _apiKey = keyCtrl.text.trim();
                  _course = c;
                  _paperNo = pNo;
                  _qNo = 1;
                  _lang = l;
                  _rate = r;
                  _timerSec = mins * 60;
                  _leftSec = _timerSec;
                  _mode = 'learn';
                  _awaitingTestAnswer = false;
                });
                await _saveState();
                await _tts.setLanguage(_lang == 'English' ? 'en-IN' : 'hi-IN');
                await _tts.setSpeechRate(_rate);
                if (ctx.mounted) Navigator.pop(ctx);
                await _loadQuestion(resetClock: true);
              },
              child: const Text('सेव व शुरू करें'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('SamajhAaya'),
        actions: [
          IconButton(icon: const Icon(Icons.workspace_premium), onPressed: _openPlans),
          IconButton(icon: const Icon(Icons.settings), onPressed: _openSettings),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Colors.indigo.shade50,
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_stageSummary, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _explainFromRoot,
                        icon: const Icon(Icons.account_tree, size: 16),
                        label: const Text('जड़ से समझाओ'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: _busy ? null : _onNextPressed,
                        icon: const Icon(Icons.arrow_forward, size: 16),
                        label: Text(_qNo < _maxQuestionsInSet ? 'नेक्स्ट' : 'टेस्ट शुरू करें'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _startSameTypeTest(resetScore: _mode != 'test'),
                        icon: const Icon(Icons.quiz, size: 16),
                        label: const Text('उसी टाइप का टेस्ट'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_status.isNotEmpty) const LinearProgressIndicator(minHeight: 3),
          Expanded(
            child: ListView.builder(
              controller: _scrollCtrl,
              padding: const EdgeInsets.all(12),
              itemCount: _feed.length,
              itemBuilder: (ctx, i) {
                final it = _feed[i];
                final isUser = it.role == 'user';
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  color: isUser
                      ? Colors.indigo.shade50
                      : (it.passed ? Colors.green.shade50 : Colors.white),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(it.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                            ),
                            if (!isUser && it.role == 'assistant')
                              IconButton(
                                icon: const Icon(Icons.volume_up, size: 20),
                                onPressed: () => _tts.speak(it.body),
                              ),
                          ],
                        ),
                        if (it.imageFile != null) ...[
                          const SizedBox(height: 6),
                          Image.file(it.imageFile!, height: 140),
                        ],
                        const SizedBox(height: 6),
                        SelectableText(it.body),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.image),
                    onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                  ),
                  IconButton(
                    icon: const Icon(Icons.camera_alt),
                    onPressed: _busy ? null : () => _pick(ImageSource.camera),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _msgCtrl,
                      decoration: const InputDecoration(
                        hintText: 'टेस्ट उत्तर या अपना सवाल लिखें...',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onSubmitted: (v) => _handleInput(v),
                    ),
                  ),
                  IconButton(
                    icon: Icon(_listening ? Icons.mic : Icons.mic_none),
                    onPressed: _busy ? null : _voice,
                  ),
                  IconButton(
                    icon: const Icon(Icons.send),
                    onPressed: _busy ? null : () => _handleInput(_msgCtrl.text),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
