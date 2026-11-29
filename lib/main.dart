import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GlobalCeoBusinessApp());
}

class GlobalCeoBusinessApp extends StatelessWidget {
  const GlobalCeoBusinessApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CEO Business AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.indigo,
        scaffoldBackgroundColor: const Color(0xFFF5F6FA),
      ),
      home: const GlobalCeoHomePage(),
    );
  }
}

class GlobalCeoHomePage extends StatefulWidget {
  const GlobalCeoHomePage({super.key});

  @override
  State<GlobalCeoHomePage> createState() => _GlobalCeoHomePageState();
}

class _GlobalCeoHomePageState extends State<GlobalCeoHomePage> {
  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _bizNameCtrl = TextEditingController();
  final TextEditingController _saleCtrl = TextEditingController();
  final TextEditingController _costCtrl = TextEditingController();
  final TextEditingController _expenseCtrl = TextEditingController();

  bool _loading = true;
  bool _aiLoading = false;

  String _currency = '₹';
  String _geminiApiKey = '';
  String _aiAdviceText = '';

  String _lockedPhone = '';
  String _businessName = '';
  bool _isLocked = false;

  int _totalSale = 0;
  int _totalCost = 0;
  int _totalExpense = 0;

  static const List<String> _currencies = ['₹', '\$', '€', 'AED'];

  static const String _kApiKey = 'ceo_global_byok_key';
  static const String _kCurrency = 'ceo_global_currency';
  static const String _kActivePhone = 'ceo_global_active_phone';
  static const String _kLockedMap = 'ceo_global_locked_businesses_map';

  int get _netProfit => _totalSale - _totalCost - _totalExpense;

  String get _breakEvenSummary {
    final int totalOutflow = _totalCost + _totalExpense;
    if (_totalSale <= 0) {
      return 'बिक्री (Sale) शून्य है — पहले बिक्री और लागत/खर्चे की एंट्री डालें।';
    }
    if (_netProfit >= 0) {
      return 'ब्रेक-ईवन पार हो चुका है — लागत व खर्च निकलने के बाद $_currency$_netProfit बचत में है।';
    }
    final double variableRatio = (_totalCost / _totalSale).clamp(0.0, 0.95);
    final double contributionMargin = 1.0 - variableRatio;
    if (contributionMargin <= 0.05) {
      return 'माल की लागत (Cost) बिक्री के बहुत करीब है — मार्जिन सुधारने की ज़रूरत है।';
    }
    final int neededSale = (totalOutflow / contributionMargin).ceil();
    final int extraSaleNeeded = (neededSale - _totalSale).clamp(0, 1 << 30);
    return 'ब्रेक-ईवन के लिए कुल बिक्री लगभग $_currency$neededSale होनी चाहिए (अभी $_currency$extraSaleNeeded और बिक्री चाहिए)।';
  }

  @override
  void initState() {
    super.initState();
    _initFromSharedPrefs();
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _bizNameCtrl.dispose();
    _saleCtrl.dispose();
    _costCtrl.dispose();
    _expenseCtrl.dispose();
    super.dispose();
  }

  String _normalizePhone(String raw) {
    final String digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 10) {
      return digits.substring(digits.length - 10);
    }
    return digits;
  }

  Future> _readAllLockedMap(SharedPreferences prefs) async {
    final String? raw = prefs.getString(_kLockedMap);
    if (raw == null || raw.trim().isEmpty) return <String, dynamic>{};
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _writeAllLockedMap(SharedPreferences prefs, Map<String, dynamic> map) async {
    await prefs.setString(_kLockedMap, jsonEncode(map));
  }

  Future<void> _initFromSharedPrefs() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    _geminiApiKey = prefs.getString(_kApiKey) ?? '';
    final String savedCurr = prefs.getString(_kCurrency) ?? '₹';
    _currency = _currencies.contains(savedCurr) ? savedCurr : '₹';
    final String activePhone = _normalizePhone(prefs.getString(_kActivePhone) ?? '');

    if (activePhone.length == 10) {
      _phoneCtrl.text = activePhone;
      await _checkOrLoadPhone(activePhone, silent: true);
    }

    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _setCurrency(String newCurr) async {
    if (!_currencies.contains(newCurr)) return;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCurrency, newCurr);
    if (mounted) {
      setState(() => _currency = newCurr);
    }
  }

  Future<void> _checkOrLoadPhone(String rawPhone, {bool silent = false}) async {
    final String phone = _normalizePhone(rawPhone);
    if (phone.length != 10) {
      if (!silent) _snack('कृपया सही 10 अंकों का मोबाइल नंबर डालें।');
      return;
    }

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kActivePhone, phone);
    final Map<String, dynamic> allMap = await _readAllLockedMap(prefs);

    final dynamic existingRaw = allMap[phone];
    if (existingRaw is Map<String, dynamic>) {
      if (mounted) {
        setState(() {
          _lockedPhone = phone;
          _businessName = (existingRaw['businessName'] ?? '').toString();
          _isLocked = (existingRaw['isLocked'] as bool?) ?? true;
          _totalSale = (existingRaw['totalSale'] as num?)?.toInt() ?? 0;
          _totalCost = (existingRaw['totalCost'] as num?)?.toInt() ?? 0;
          _totalExpense = (existingRaw['totalExpense'] as num?)?.toInt() ?? 0;
          _aiAdviceText = '';
        });
      }
      if (!silent) {
        _snack('इस नंबर पर पहले से लॉक बिज़नेस मौजूद है। वही लोड किया गया।');
      }
    } else {
      if (mounted) {
        setState(() {
          _lockedPhone = phone;
          _businessName = '';
          _isLocked = false;
          _totalSale = 0;
          _totalCost = 0;
          _totalExpense = 0;
          _aiAdviceText = '';
        });
      }
      if (!silent) {
        _snack('नया नंबर मिला। बिज़नेस का नाम डालकर इसे लॉक करें।');
      }
    }
  }

  Future<void> _lockBusinessForPhone() async {
    final String phone = _normalizePhone(_lockedPhone.isNotEmpty ? _lockedPhone : _phoneCtrl.text);
    final String bizName = _bizNameCtrl.text.trim();

    if (phone.length != 10) {
      _snack('पहले 10 अंकों का मोबाइल नंबर डालें।');
      return;
    }
    if (bizName.isEmpty) {
      _snack('कृपया बिज़नेस का नाम लिखें।');
      return;
    }

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kActivePhone, phone);
    final Map<String, dynamic> allMap = await _readAllLockedMap(prefs);

    final dynamic existingRaw = allMap[phone];
    if (existingRaw is Map<String, dynamic>) {
      if (mounted) {
        setState(() {
          _lockedPhone = phone;
          _businessName = (existingRaw['businessName'] ?? bizName).toString();
          _isLocked = true;
          _totalSale = (existingRaw['totalSale'] as num?)?.toInt() ?? 0;
          _totalCost = (existingRaw['totalCost'] as num?)?.toInt() ?? 0;
          _totalExpense = (existingRaw['totalExpense'] as num?)?.toInt() ?? 0;
        });
      }
      _snack('यह नंबर पहले से लॉक है, नया बिज़नेस नहीं जुड़ सकता।');
      return;
    }

    final Map<String, dynamic> record = <String, dynamic>{
      'phone': phone,
      'businessName': bizName,
      'isLocked': true,
      'totalSale': 0,
      'totalCost': 0,
      'totalExpense': 0,
    };
    allMap[phone] = record;
    await _writeAllLockedMap(prefs, allMap);

    _bizNameCtrl.clear();
    if (mounted) {
      setState(() {
        _lockedPhone = phone;
        _businessName = bizName;
        _isLocked = true;
        _totalSale = 0;
        _totalCost = 0;
        _totalExpense = 0;
      });
    }
    _snack('बिज़नेस "$_businessName" नंबर $phone पर लॉक हो गया।');
  }

  Future<void> _saveAccountingEntry() async {
    if (!_isLocked || _lockedPhone.length != 10) return;

    final int sale = int.tryParse(_saleCtrl.text.trim()) ?? 0;
    final int cost = int.tryParse(_costCtrl.text.trim()) ?? 0;
    final int exp = int.tryParse(_expenseCtrl.text.trim()) ?? 0;

    if (sale == 0 && cost == 0 && exp == 0) {
      _snack('कम से कम एक राशि (सेल, लागत या खर्चा) डालें।');
      return;
    }

    final int nextSale = _totalSale + sale;
    final int nextCost = _totalCost + cost;
    final int nextExp = _totalExpense + exp;

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final Map<String, dynamic> allMap = await _readAllLockedMap(prefs);
    allMap[_lockedPhone] = <String, dynamic>{
      'phone': _lockedPhone,
      'businessName': _businessName,
      'isLocked': true,
      'totalSale': nextSale,
      'totalCost': nextCost,
      'totalExpense': nextExp,
    };
    await _writeAllLockedMap(prefs, allMap);

    _saleCtrl.clear();
    _costCtrl.clear();
    _expenseCtrl.clear();
    if (mounted) {
      setState(() {
        _totalSale = nextSale;
        _totalCost = nextCost;
        _totalExpense = nextExp;
      });
    }
    _snack('हिसाब SharedPreferences में सेव हो गया।');
  }

  Future<void> _askAiAnalysis() async {
    final String key = _geminiApiKey.trim();
    if (key.isEmpty) {
      _snack('ऊपर चाबी आइकन से अपनी Gemini API Key (BYOK) सेव करें।');
      return;
    }

    setState(() => _aiLoading = true);

    final String statusLabel =
        _netProfit >= 0 ? 'प्रॉफिट (+$_currency$_netProfit)' : 'घाटा (-$_currency${_netProfit.abs()})';
    final String prompt = '''
आप एक ज़मीनी हक़ीक़त समझने वाले ग्लोबल बिज़नेस CEO सलाहकार हैं।
बिज़नेस का नाम: $_businessName
करेंसी: $_currency
कुल बिक्री (Sale): $_currency$_totalSale
कुल माल लागत (Cost): $_currency$_totalCost
कुल अन्य खर्चा (Expense): $_currency$_totalExpense
असली स्थिति: $statusLabel
ब्रेक-ईवन स्थिति: $_breakEvenSummary

बिज़नेस मालिक को सरल हिंदी में समझाएं:
1. अभी बिज़नेस की ज़मीनी हक़ीक़त और ब्रेक-ईवन स्थिति क्या है।
2. मुनाफ़ा कहाँ घट सकता है या पैसा कहाँ अटक सकता है।
3. प्रॉफिट सुधारने के लिए अगले 3 ठोस कदम क्या होने चाहिए।

कोई झूठा वादा न करें। किसी तरह का markdown (*, #, -, >) न लिखें, साफ़ सादे वाक्यों में लिखें।
''';

    try {
      final Uri uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
      );
      final http.Response res = await http
          .post(
            uri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'x-goog-api-key': key,
            },
            body: jsonEncode(<String, dynamic>{
              'contents': >[
                <String, dynamic>{
                  'parts': >[
                    <String, dynamic>{'text': prompt}
                  ]
                }
              ]
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (res.statusCode == 200) {
        final Map<String, dynamic> data = jsonDecode(res.body) as Map<String, dynamic>;
        final List<dynamic> candidates = data['candidates'] as List<dynamic>? ?? <dynamic>[];
        String reply = '';
        if (candidates.isNotEmpty) {
          final Map<String, dynamic> firstCandidate =
              candidates.first as Map<String, dynamic>? ?? <String, dynamic>{};
          final Map<String, dynamic> contentMap =
              firstCandidate['content'] as Map<String, dynamic>? ?? <String, dynamic>{};
          final List<dynamic> parts = contentMap['parts'] as List<dynamic>? ?? <dynamic>[];
          reply = parts
              .map((dynamic p) => (p as Map<String, dynamic>?)?['text']?.toString() ?? '')
              .join('\n')
              .trim();
        }
        if (reply.isNotEmpty && mounted) {
          setState(() => _aiAdviceText = reply);
        } else {
          _snack('AI से खाली जवाब मिला।');
        }
      } else {
        _snack('AI अनुरोध विफल रहा (कोड ${res.statusCode})।');
      }
    } catch (e) {
      _snack('AI त्रुटि: $e');
    } finally {
      if (mounted) setState(() => _aiLoading = false);
    }
  }

  void _openByokDialog() {
    final TextEditingController keyCtrl = TextEditingController(text: _geminiApiKey);
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('BYOK सेटिंग्स (Gemini API Key)'),
        content: TextField(
          controller: keyCtrl,
          decoration: const InputDecoration(
            labelText: 'Gemini API Key',
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('रद्द करें')),
          FilledButton(
            onPressed: () async {
              final SharedPreferences prefs = await SharedPreferences.getInstance();
              _geminiApiKey = keyCtrl.text.trim();
              await prefs.setString(_kApiKey, _geminiApiKey);
              if (ctx.mounted) Navigator.pop(ctx);
              _snack('BYOK API Key सेव हो गई।');
            },
            child: const Text('सेव करें'),
          ),
        ],
      ),
    );
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final bool hasByok = _geminiApiKey.trim().isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('CEO Business AI'),
        actions: <Widget>[
          DropdownButton<String>(
            value: _currency,
            underline: const SizedBox.shrink(),
            items: _currencies
                .map((String c) => DropdownMenuItem<String>(value: c, child: Text(c)))
                .toList(),
            onChanged: (String? v) {
              if (v != null) _setCurrency(v);
            },
          ),
          IconButton(
            icon: const Icon(Icons.key),
            tooltip: 'BYOK API Key',
            onPressed: _openByokDialog,
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (_aiLoading) const LinearProgressIndicator(minHeight: 3),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: <Widget>[
                Card(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const Text(
                          '1 मोबाइल नंबर = 1 लॉक बिज़नेस',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Currency: $_currency • Storage: SharedPreferences • BYOK: ${hasByok ? "Set" : "Not Set"}',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _phoneCtrl,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'मोबाइल नंबर (10 अंक)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: () => _checkOrLoadPhone(_phoneCtrl.text),
                          icon: const Icon(Icons.verified_user),
                          label: const Text('नंबर जांचें / लॉक आईडी खोलें'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (_lockedPhone.length == 10 && !_isLocked)
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            'नंबर $_lockedPhone के लिए बिज़नेस लॉक करें',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'लॉक होने के बाद इस मोबाइल नंबर पर बिज़नेस नाम या आईडी नहीं बदलेगी।',
                            style: TextStyle(fontSize: 12),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _bizNameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'बिज़नेस का नाम',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: _lockBusinessForPhone,
                            child: const Text('बिज़नेस लॉक करें'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_isLocked) ...<Widget>[
                  Card(
                    color: Colors.indigo.shade50,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              const Icon(Icons.lock, size: 18),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'लॉक बिज़नेस: $_businessName',
                                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text('लॉक नंबर: $_lockedPhone'),
                          const Divider(height: 20),
                          Text('कुल बिक्री (Sale): $_currency$_totalSale'),
                          Text('कुल माल लागत (Cost): $_currency$_totalCost'),
                          Text('कुल अन्य खर्चा (Expense): $_currency$_totalExpense'),
                          const SizedBox(height: 6),
                          Text(
                            'असली स्थिति: ${_netProfit >= 0 ? "+$_currency$_netProfit (प्रॉफिट)" : "-$_currency${_netProfit.abs()} (घाटा)"}',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _breakEvenSummary,
                            style: const TextStyle(fontSize: 13),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _aiLoading ? null : _askAiAnalysis,
                              icon: const Icon(Icons.psychology),
                              label: Text(
                                _aiLoading ? 'AI विश्लेषण जारी...' : 'AI से बिज़नेस की स्थिति व सुधार जानें',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_aiAdviceText.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 12),
                    Card(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'AI बिज़नेस सलाहकार रिपोर्ट',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 8),
                            SelectableText(
                              _aiAdviceText,
                              style: const TextStyle(fontSize: 14, height: 1.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          const Text(
                            'बिज़नेस हिसाब जोड़ें',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _saleCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'बिक्री / Sale ($_currency)',
                              border: const OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _costCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'माल की लागत / Cost ($_currency)',
                              border: const OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _expenseCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'अन्य खर्चा / Expense ($_currency)',
                              border: const OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: _saveAccountingEntry,
                            child: const Text('हिसाब सेव करें'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
