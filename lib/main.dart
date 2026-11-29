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
  static const int _questionsPerPaper = 5;

  static const Map<String, List<String>> _courses = {
    'दिल्ली पुलिस (Delhi Police)': [
      'सामान्य ज्ञान व करंट अफेयर्स',
      'तर्कशक्ति / रीजनिंग',
      'संख्यात्मक योग्यता / गणित',
      'कंप्यूटर फंडामेंटल',
      'संविधान, इतिहास व भूगोल',
    ],
    'SSC GD / Constable': [
      'सामान्य ज्ञान व सामान्य विज्ञान',
      'प्रारंभिक गणित',
      'तर्कशक्ति / रीजनिंग',
      'हिंदी व्याकरण',
      'अंग्रेजी शब्दावली व बोध',
    ],
    '10वीं / 12वीं बोर्ड परीक्षा': [
      'गणित',
      'विज्ञान',
      'सामाजिक विज्ञान',
      'हिंदी',
      'अंग्रेजी',
    ],
    'सामान्य प्रतियोगी परीक्षा': [
      'अंकगणित व संख्या पद्धति',
      'रीजनिंग',
      'सामान्य अध्ययन',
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

  // 50 प्रैक्टिस पेपर व विषय टाइमर स्टेट
  int _paperNo = 1; // 1 से 50
  int _qIndexInPaper = 0; // 0 से 4
  int _subjIdx = 0;
  int _timerSec = 3600;
  int _leftSec = 3600;
  int _testAttempts = 0;

  // मोड: 'solve' (एक-एक सवाल व हल) | 'test' (उसी टाइप का टेस्ट)
  String _mode = 'solve';
  String _currentQuestionText = '';
  String _currentAnswerKey = '';
  bool _awaitingUnderstandConfirm = false;
  bool _awaitingTestInput = false;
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

  String get _currentSubject =>
      _subjects[_subjIdx.clamp(0, _subjects.length - 1)];

  String get _clockText {
    final h = _leftSec ~/ 3600;
    final m = (_leftSec % 3600) ~/ 60;
    final s = _leftSec % 60;
    return h > 0
        ? '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
        : '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String get _stageSummary {
    final modeLabel = _mode == 'test' ? 'उसी टाइप का टेस्ट' : 'पेपर हल (सवाल ${_qIndexInPaper + 1}/$_questionsPerPaper)';
    return 'पेपर $_paperNo/$_totalPapers • विषय ${_subjIdx + 1}/${_subjects.length}: $_currentSubject • $modeLabel • $_clockText';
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
      _qIndexInPaper = (p.getInt('q_idx') ?? 0).clamp(0, _questionsPerPaper - 1);
      _subjIdx = (p.getInt('subj_idx') ?? 0).clamp(0, _subjects.length - 1);
      _timerSec = p.getInt('timer_sec') ?? 3600;
      _leftSec = p.getInt('left_sec') ?? _timerSec;
      _testAttempts = p.getInt('test_attempts') ?? 0;
      _mode = p.getString('mode') ?? 'solve';
      _currentQuestionText = p.getString('cur_q') ?? '';
      _currentAnswerKey = p.getString('cur_ans') ?? '';
      _awaitingUnderstandConfirm = p.getBool('wait_confirm') ?? false;
      _awaitingTestInput = p.getBool('wait_test') ?? false;
      _usedQuestions.clear();
      _usedQuestions.addAll(p.getStringList('used_q') ?? []);
    });

    await _tts.setLanguage(_lang == 'English' ? 'en-IN' : 'hi-IN');
    await _tts.setSpeechRate(_rate);

    if (_feed.isEmpty) {
      await _startPaperQuestion(resetClock: true);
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
    await p.setInt('q_idx', _qIndexInPaper);
    await p.setInt('subj_idx', _subjIdx);
    await p.setInt('timer_sec', _timerSec);
    await p.setInt('left_sec', _leftSec);
    await p.setInt('test_attempts', _testAttempts);
    await p.setString('mode', _mode);
    await p.setString('cur_q', _currentQuestionText);
    await p.setString('cur_ans', _currentAnswerKey);
    await p.setBool('wait_confirm', _awaitingUnderstandConfirm);
    await p.setBool('wait_test', _awaitingTestInput);
    await p.setStringList('used_q', _usedQuestions.take(80).toList());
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
    setState(() {
      if (_subjIdx < _subjects.length - 1) {
        final doneSubj = _currentSubject;
        _subjIdx += 1;
        _qIndexInPaper = 0;
        _mode = 'solve';
        _awaitingUnderstandConfirm = false;
        _awaitingTestInput = false;
        _leftSec = _timerSec;
        _feed.add(
          FeedItem(
            role: 'system',
            title: '$doneSubj का टाइमर पूरा -> $_currentSubject शुरू',
            body: 'अगले विषय "$_currentSubject" का टाइमर ($_clockText) शुरू हो गया है।',
          ),
        );
      } else {
        _subjIdx = 0;
        _qIndexInPaper = 0;
        _mode = 'solve';
        _awaitingUnderstandConfirm = false;
        _awaitingTestInput = false;
        _leftSec = _timerSec;
        _feed.add(
          FeedItem(
            role: 'system',
            title: 'सभी विषयों का टाइमर चक्र पूरा',
            body: 'अगला चरण शुरू हो रहा है।',
          ),
        );
      }
    });
    await _saveState();
    _scrollEnd();
    await _startPaperQuestion(resetClock: false);
    _startClock();
  }

  String _cleanText(String s) => s
      .replaceAll(RegExp(r'\*\*|##|---|>'), '')
      .replaceAll(r'$', '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();

  String _basePromptRules() {
    final langLine = _lang == 'English'
        ? 'Respond clearly in simple English.'
        : 'स्पष्ट, शांत और सरल हिन्दी में उत्तर दो।';
    final recentList = _usedQuestions.isEmpty
        ? 'कोई नहीं'
        : _usedQuestions.skip((_usedQuestions.length - 20).clamp(0, _usedQuestions.length)).join(' | ');
    return '''
$langLine
सख्त नियम:
1. जवाब लिखने से पहले मन में पूरा गणित, तर्क और उत्तर पक्का कर लो।
2. बीच में खुद को काटते हुए गलत संख्याएँ मत बदलो। "माफ करना", "रुकिए दोबारा जोड़ते हैं" या रूखी/अपमानजनक भाषा बिल्कुल मत लिखो।
3. पहले पूछे गए इन प्रश्नों को दोबारा मत दोहराओ, हर बार अलग प्रैक्टिस प्रश्न बनाओ: $recentList
4. Markdown (**, ##, ---, >) और LaTeX (\$) बिल्कुल मत लिखो।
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
              .timeout(const Duration(seconds: 25));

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

  // पेपर का एक-एक सवाल और हल दिखाना
  Future<void> _startPaperQuestion({bool resetClock = false}) async {
    if (_busy) return;
    if (resetClock) {
      _leftSec = _timerSec;
      _startClock();
    }

    setState(() {
      _mode = 'solve';
      _awaitingTestInput = false;
      _busy = true;
      _status = 'पेपर $_paperNo/$_totalPapers • $_currentSubject का सवाल ${_qIndexInPaper + 1} तैयार हो रहा है...';
    });

    try {
      final prompt = '''
${_basePromptRules()}
कोर्स: $_course
प्रैक्टिस पेपर: $_paperNo / $_totalPapers
विषय: $_currentSubject
सवाल क्रमांक: ${_qIndexInPaper + 1} / $_questionsPerPaper

इस पेपर के लिए एक स्पष्ट परीक्षा सवाल और उसका सही हल इस तरह लिखो:
सवाल: [यहाँ प्रश्न लिखें]
हल: [यहाँ स्पष्ट चरणबद्ध हल लिखें]
पक्का उत्तर: [यहाँ अंतिम एकल/स्पष्ट उत्तर लिखें]

क्या यह हल समझ आ गया? (हां लिखें या "दोबारा" लिखें)
''';
      final raw = await _callGemini(prompt);
      final qMatch = RegExp(r'सवाल:\s*(.*)').firstMatch(raw);
      final aMatch = RegExp(r'पक्का उत्तर:\s*(.*)').firstMatch(raw);
      final qText = qMatch?.group(1)?.trim() ?? raw;
      final ansKey = aMatch?.group(1)?.trim() ?? '';

      _usedQuestions.add(qText.length > 65 ? qText.substring(0, 65) : qText);

      setState(() {
        _currentQuestionText = qText;
        _currentAnswerKey = ansKey;
        _awaitingUnderstandConfirm = true;
        _feed.add(
          FeedItem(
            role: 'assistant',
            title: 'पेपर $_paperNo/$_totalPapers • $_currentSubject (सवाल ${_qIndexInPaper + 1}/$_questionsPerPaper)',
            body: raw,
          ),
        );
      });
      await _saveState();
    } catch (e) {
      _snack(e.toString());
    } finally {
      setState(() {
        _busy = false;
        _status = '';
      });
      _scrollEnd();
    }
  }

  // पेपर पूरा होने के बाद उसी टाइप का टेस्ट प्रश्न देना
  Future<void> _startSameTypeTest() async {
    if (_busy) return;
    setState(() {
      _mode = 'test';
      _awaitingUnderstandConfirm = false;
      _awaitingTestInput = true;
      _busy = true;
      _status = 'पेपर $_paperNo के टाइप का टेस्ट प्रश्न तैयार हो रहा है...';
    });

    try {
      final prompt = '''
${_basePromptRules()}
कोर्स: $_course
प्रैक्टिस पेपर: $_paperNo / $_totalPapers
विषय: $_currentSubject
टेस्ट प्रयास: ${_testAttempts + 1}

अभी जो सवाल हल कराया गया था, उसी टाइप का एक नया परीक्षा प्रश्न पूछो।
साथ में उत्तर मत लिखो। सिर्फ सवाल लिखो और नीचे उत्तर भेजने को कहो।
''';
      final qText = await _callGemini(prompt);
      _usedQuestions.add(qText.length > 65 ? qText.substring(0, 65) : qText);

      setState(() {
        _currentQuestionText = qText;
        _feed.add(
          FeedItem(
            role: 'assistant',
            title: 'उसी टाइप का टेस्ट • पेपर $_paperNo • प्रयास #${_testAttempts + 1}',
            body: qText,
          ),
        );
      });
      await _saveState();
    } catch (e) {
      _snack(e.toString());
    } finally {
      setState(() {
        _busy = false;
        _status = '';
      });
      _scrollEnd();
    }
  }

  bool _isAffirmative(String input) {
    final s = input.trim().toLowerCase();
    return s == 'हां' || s == 'हाँ' || s == 'ha' || s == 'haan' || s == 'yes' || s == 'next' || s == 'आगे' || s == 'समझ आ गया';
  }

  bool _isRepeatRequest(String input) {
    final s = input.trim().toLowerCase();
    return s == 'नहीं' || s == 'nahi' || s == 'no' || s == 'दोबारा' || s == 'फिर से' || s == 'repeat';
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
          title: 'आपका इनपुट',
          body: t.isNotEmpty ? t : 'छवि भेजी गई',
          imageFile: img,
        ),
      );
    });
    _scrollEnd();

    try {
      // 1. सॉल्व मोड में: समझ आया ("हां") या दोबारा ("नहीं")
      if (_mode == 'solve' && _awaitingUnderstandConfirm && img == null) {
        if (_isRepeatRequest(t)) {
          final repeatPrompt = '''
${_basePromptRules()}
सवाल: $_currentQuestionText
छात्र ने कहा कि यह हल दोबारा समझाएं।
इसे और आसान शब्दों में कदम-दर-कदम दोबारा समझाओ और अंत में पूछो: क्या अब समझ आ गया?
''';
          final exp = await _callGemini(repeatPrompt);
          setState(() {
            _feed.add(
              FeedItem(
                role: 'assistant',
                title: 'दोबारा समझें • सवाल ${_qIndexInPaper + 1}/$_questionsPerPaper',
                body: exp,
              ),
            );
          });
          await _saveState();
          return;
        }

        if (_isAffirmative(t)) {
          if (_qIndexInPaper < _questionsPerPaper - 1) {
            setState(() {
              _qIndexInPaper += 1;
              _awaitingUnderstandConfirm = false;
            });
            await _saveState();
            setState(() => _busy = false);
            await _startPaperQuestion(resetClock: false);
            return;
          } else {
            // पेपर के सभी सवाल सॉल्व हो गए -> उसी टाइप का टेस्ट शुरू
            setState(() {
              _awaitingUnderstandConfirm = false;
              _testAttempts = 0;
            });
            await _saveState();
            setState(() => _busy = false);
            await _startSameTypeTest();
            return;
          }
        }
      }

      // 2. टेस्ट मोड में: बिना असली/सही उत्तर के कभी पास न करें
      if (_mode == 'test' && _awaitingTestInput) {
        final lower = t.toLowerCase();
        final looksLikeEmptyOrSkip = t.isEmpty && img == null
            ? true
            : (lower == 'next' ||
                lower == 'skip' ||
                t == 'आगे' ||
                t == 'पता नहीं' ||
                t == 'नहीं पता' ||
                _isAffirmative(t));

        if (looksLikeEmptyOrSkip) {
          setState(() {
            _testAttempts += 1;
            _feed.add(
              FeedItem(
                role: 'assistant',
                title: 'टेस्ट परिणाम: फेल (सही उत्तर दें)',
                body: 'सिर्फ "next" या खाली जवाब से टेस्ट पास नहीं होता। पहले इस सवाल का सही उत्तर लिखें या हल भेजें:\n\n$_currentQuestionText',
              ),
            );
          });
          await _saveState();
          return;
        }

        final evalPrompt = '''
${_basePromptRules()}
कोर्स: $_course
प्रैक्टिस पेपर: $_paperNo / $_totalPapers
विषय: $_currentSubject
टेस्ट प्रश्न: $_currentQuestionText
मानक उत्तर संकेत: $_currentAnswerKey
छात्र का उत्तर: $t

सख्त मूल्यांकन नियम:
- छात्र का उत्तर सच में सही और तार्किक हो तभी VERDICT: PASS लिखें।
- यदि उत्तर गलत, अधूरा या अनुमान/तुक्का हो तो VERDICT: FAIL लिखें।

पहले एक लाइन में लिखें:
VERDICT: PASS या VERDICT: FAIL

फिर नीचे सरल भाषा में लिखें:
1. सही उत्तर और स्पष्ट हल
2. मुख्य सीख
''';
        final rawEval = await _callGemini(evalPrompt, img: img);
        final isPass = rawEval.contains('VERDICT: PASS') && !rawEval.contains('VERDICT: FAIL');
        final displayBody = rawEval
            .replaceAll('VERDICT: PASS', isPass ? 'टेस्ट परिणाम: पास' : 'टेस्ट परिणाम: फेल')
            .replaceAll('VERDICT: FAIL', 'टेस्ट परिणाम: फेल (दोबारा अभ्यास ज़रूरी)')
            .trim();

        setState(() {
          if (isPass) {
            _testAttempts = 0;
            _awaitingTestInput = false;
            _mode = 'solve';
            _qIndexInPaper = 0;
            if (_paperNo < _totalPapers) {
              _paperNo += 1;
            }
            if (_subjIdx < _subjects.length - 1) {
              _subjIdx += 1;
            } else {
              _subjIdx = 0;
            }
            _leftSec = _timerSec;
          } else {
            _testAttempts += 1;
          }

          _feed.add(
            FeedItem(
              role: 'assistant',
              title: isPass
                  ? 'टेस्ट पास • अगला पेपर $_paperNo/$_totalPapers खुला'
                  : 'टेस्ट फेल • इसी टाइप का दोबारा प्रयास करें',
              body: displayBody,
              passed: isPass,
            ),
          );
        });
        await _saveState();

        if (isPass) {
          _startClock();
          setState(() => _busy = false);
          await _startPaperQuestion(resetClock: false);
          return;
        }
        return;
      }

      // 3. सामान्य सवाल/डाउट का उत्तर
      final generalPrompt = '''
${_basePromptRules()}
कोर्स: $_course
पेपर: $_paperNo/$_totalPapers • विषय: $_currentSubject
छात्र का प्रश्न/उत्तर: $t

स्पष्ट, सही और छोटा उत्तर दो।
''';
      final ans = await _callGemini(generalPrompt, img: img);
      setState(() {
        _feed.add(
          FeedItem(
            role: 'assistant',
            title: 'स्पष्ट हल • $_currentSubject',
            body: ans,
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
          '• 50 डेली प्रैक्टिस पेपर + उसी टाइप के टेस्ट\n'
          '• 10 दिन फ्री ट्रायल व किफायती डेली एक्सेस\n'
          '• सक्सेस प्लेज: चयन/प्लेसमेंट पर ₹10,000 प्रतिबद्धता',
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

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLoc) => AlertDialog(
          title: const Text('कोर्स, टाइमर व सेटिंग्स'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: c,
                  decoration: const InputDecoration(labelText: 'कोर्स'),
                  items: _courses.keys.map((k) => DropdownMenuItem(value: k, child: Text(k))).toList(),
                  onChanged: (v) {
                    if (v != null) setLoc(() => c = v);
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
                final courseChanged = _course != c;
                setState(() {
                  _apiKey = keyCtrl.text.trim();
                  _course = c;
                  _lang = l;
                  _rate = r;
                  _timerSec = mins * 60;
                  _leftSec = _timerSec;
                  if (courseChanged) {
                    _paperNo = 1;
                    _qIndexInPaper = 0;
                    _subjIdx = 0;
                    _mode = 'solve';
                    _testAttempts = 0;
                    _awaitingUnderstandConfirm = false;
                    _awaitingTestInput = false;
                    _feed.clear();
                  }
                });
                await _saveState();
                await _tts.setLanguage(_lang == 'English' ? 'en-IN' : 'hi-IN');
                await _tts.setSpeechRate(_rate);
                if (ctx.mounted) Navigator.pop(ctx);
                await _startPaperQuestion(resetClock: true);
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
                        onPressed: _busy ? null : () => _handleInput('नहीं'),
                        icon: const Icon(Icons.replay, size: 16),
                        label: const Text('दोबारा समझाओ'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _handleInput('हां'),
                        icon: const Icon(Icons.check_circle_outline, size: 16),
                        label: const Text('हां, अगला सवाल'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: _busy ? null : _startSameTypeTest,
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
                        hintText: 'हां / नहीं / टेस्ट उत्तर या सवाल लिखें...',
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
