import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TypewriterBillApp());
}

class TypewriterBillApp extends StatelessWidget {
  const TypewriterBillApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'बोलकर बिल बनाओ',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.green,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0F0D),
      ),
      home: const TypewriterBillScreen(),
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

  static Map extractFromLongSpeech(String rawSpeech, Map savedRates) {
    final cleaned = _normalizeNumbers(rawSpeech);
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
      final itemKey = key.toString().toLowerCase().trim();
      if (itemKey.isEmpty) return;

      int searchStart = 0;
      while (searchStart < cleaned.length) {
        final foundIdx = cleaned.indexOf(itemKey, searchStart);
        if (foundIdx == -1) break;
        matches.add({
          'name': itemKey,
          'rate': (rateVal as num).toDouble(),
          'pos': foundIdx,
        });
        searchStart = foundIdx + itemKey.length;
      }
    });

    matches.sort((a, b) {
      final pa = (a as Map)['pos'] as int;
      final pb = (b as Map)['pos'] as int;
      return pa.compareTo(pb);
    });

    final List extractedItems = [];

    for (int i = 0; i < matches.length; i++) {
      final m = matches[i] as Map;
      final String itemName = m['name'] as String;
      final double savedRate = m['rate'] as double;
      final int pos = m['pos'] as int;

      final int prevEnd = i == 0
          ? 0
          : ((matches[i - 1] as Map)['pos'] as int) +
              ((matches[i - 1] as Map)['name'] as String).length;
      final String beforeSlice = cleaned.substring(prevEnd, pos);

      final int nextStart = i + 1 < matches.length
          ? ((matches[i + 1] as Map)['pos'] as int)
          : cleaned.length;
      final String afterSlice =
          cleaned.substring(pos + itemName.length, nextStart);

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

class TypewriterBillScreen extends StatefulWidget {
  const TypewriterBillScreen({super.key});

  @override
  State createState() {
    return _TypewriterBillScreenState();
  }
}

class _TypewriterBillScreenState extends State {
  static const String _billsKey = 'typewriter_bills_v1';
  static const String _ratesKey = 'typewriter_rates_v1';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _spokenBoxCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController(text: 'ग्राहक');

  Timer? _typeTimer;
  bool _isTypingBill = false;
  bool _soundEnabled = true;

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

  /// कंप्यूटर टाइपिंग जैसी हल्की "कट-कट" आवाज़ व क्लिक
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

  /// बिल को कॉलम-बाय-कॉलम "कट-कट" टाइपिंग स्टाइल में लिखना
  void _startTypewriterBill(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return;

    _typeTimer?.cancel();
    final parsed = RateListBillExtractor.extractFromLongSpeech(clean, _savedRates);
    final found = parsed['items'] as List;

    if (found.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('लिस्ट का आइटम नहीं मिला—सेटिंग्स से आइटम व रेट जोड़ें।'),
        ),
      );
      return;
    }

    setState(() {
      _nameCtrl.text = parsed['customerName'] as String;
      _isUdhaar = parsed['isUdhaar'] as bool;
      _fullParsedItems = found;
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
    sb.writeln('सामान | मात्रा | रेट | प्राइस');
    sb.writeln('------------------------------');
    for (int i = 0; i < bill.items.length; i++) {
      final it = bill.items[i] as BillLineItem;
      sb.writeln(
        '${it.name} | ${it.qty} ${it.unit} | ₹${it.rate.toStringAsFixed(0)} | ₹${it.total.toStringAsFixed(0)}',
      );
    }
    sb.writeln('------------------------------');
    sb.writeln('*कुल योग: ₹${bill.grandTotal.toStringAsFixed(0)}*');
    return sb.toString();
  }

  Future _saveBillNow() async {
    if (_visibleBillItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('पहले बोलकर बिल बनाएं।')),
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
              initialChildSize: 0.84,
              minChildSize: 0.5,
              maxChildSize: 0.95,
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
                      'सेटिंग्स • लिस्ट, बिल व उधारी',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      title: const Text(
                        'टाइपिंग "कट-कट" आवाज़',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      value: _soundEnabled,
                      onChanged: (v) {
                        setState(() => _soundEnabled = v);
                        setSheetState(() {});
                      },
                    ),
                    const SizedBox(height: 10),

                    // आइटम व रेट लिस्ट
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
                            'सामान व रेट लिस्ट',
                            style: TextStyle(
                              fontSize: 18,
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
                                    hintText: 'सामान (जैसे: आम)',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 90,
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
                                  final k = itemCtrl.text.trim().toLowerCase();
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

                    // नाम के हिसाब से उधारी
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

                    // सेव बिल की गिनती और लिस्ट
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
                                  '${bill.isUdhaar ? "उधार" : "नकद"} • ${bill.items.length} सामान • ${bill.createdAtText}',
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
          'बोलकर बिल बनाओ',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        actions: [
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
          // बड़ा माइक कार्ड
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
                GestureDetector(
                  onTap: () {
                    _playKeyCutSound();
                    _toggleMic();
                  },
                  child: CircleAvatar(
                    radius: 46,
                    backgroundColor:
                        _isListening ? Colors.redAccent : Colors.green,
                    child: Icon(
                      _isListening ? Icons.stop : Icons.mic,
                      size: 46,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _isListening
                      ? 'बोलो... मैं सुन रहा हूँ'
                      : 'बटन दबाकर बोलो',
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'जैसे: 2 किलो आम, 3 किलो सेब, नाम रमेश उधार',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: Colors.greenAccent),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _spokenBoxCtrl,
                  style: const TextStyle(fontSize: 18),
                  decoration: const InputDecoration(
                    hintText: 'बोला हुआ वाक्य यहाँ दिखेगा',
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

          // कॉलम-बाय-कॉलम टाइपराइटर बिल शीट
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

                  // कॉलम हेडर: आइटम नेम | मात्रा | रेट | प्राइस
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

                  // कॉलम-बाय-कॉलम टाइप होती लाइन्स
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

                  // सबसे नीचे कुल योग (टोटल)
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
                          'टोटल (कुल योग)',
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
