import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GeminiStyleVoiceBillApp());
}

class GeminiStyleVoiceBillApp extends StatelessWidget {
  const GeminiStyleVoiceBillApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'बोलकर बिल बनाओ',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF8AB4F8),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF131314),
      ),
      home: const GeminiVoiceBillScreen(),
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
      customerName: map['customerName'] as String? ?? 'नकद ग्राहक',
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

    String customerName = 'नकद ग्राहक';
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

class GeminiVoiceBillScreen extends StatefulWidget {
  const GeminiVoiceBillScreen({super.key});

  @override
  State createState() {
    return _GeminiVoiceBillScreenState();
  }
}

class _GeminiVoiceBillScreenState extends State {
  static const String _billsKey = 'gemini_style_bills_v1';
  static const String _ratesKey = 'gemini_style_rates_v1';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _promptCtrl = TextEditingController();
  final TextEditingController _customerNameCtrl =
      TextEditingController(text: 'नकद ग्राहक');

  bool _speechReady = false;
  bool _isListening = false;
  bool _isUdhaar = false;

  List _draftItems = [];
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
    _speech.stop();
    _promptCtrl.dispose();
    _customerNameCtrl.dispose();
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

  Future _toggleVoice() async {
    if (!_speechReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('माइक उपलब्ध नहीं—नीचे बॉक्स में बोलकर/लिखकर भेजें।'),
        ),
      );
      return;
    }

    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      if (_promptCtrl.text.trim().isNotEmpty) {
        _processPrompt(_promptCtrl.text);
      }
      return;
    }

    setState(() => _isListening = true);
    await _speech.listen(
      localeId: 'hi_IN',
      listenFor: const Duration(seconds: 40),
      pauseFor: const Duration(seconds: 5),
      onResult: (result) {
        setState(() => _promptCtrl.text = result.recognizedWords);
        if (result.finalResult) {
          setState(() => _isListening = false);
          _processPrompt(result.recognizedWords);
        }
      },
    );
  }

  void _processPrompt(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return;

    final parsed = RateListBillExtractor.extractFromLongSpeech(clean, _savedRates);
    final found = parsed['items'] as List;

    setState(() {
      _customerNameCtrl.text = parsed['customerName'] as String;
      _isUdhaar = parsed['isUdhaar'] as bool;
      _draftItems = found;
    });

    if (found.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'लिस्ट का कोई आइटम वाक्य में नहीं मिला—सेटिंग्स से आइटम व रेट जोड़ें।',
          ),
        ),
      );
    }
  }

  double get _draftTotal {
    double sum = 0;
    for (final it in _draftItems) {
      sum += (it as BillLineItem).total;
    }
    return sum;
  }

  String _formatReceipt(SavedBill bill) {
    final sb = StringBuffer();
    sb.writeln('🧾 *बिल हिसाब*');
    sb.writeln('नाम: ${bill.customerName}');
    sb.writeln('हिसाब: ${bill.isUdhaar ? "उधार (बाकी)" : "नकद"}');
    sb.writeln('समय: ${bill.createdAtText}');
    sb.writeln('-------------------');
    for (int i = 0; i < bill.items.length; i++) {
      final it = bill.items[i] as BillLineItem;
      sb.writeln(
        '${i + 1}. ${it.name} (${it.qty} ${it.unit} × ₹${it.rate.toStringAsFixed(0)}) = ₹${it.total.toStringAsFixed(0)}',
      );
    }
    sb.writeln('-------------------');
    sb.writeln('*कुल योग: ₹${bill.grandTotal.toStringAsFixed(0)}*');
    return sb.toString();
  }

  Future _saveBillByName() async {
    if (_draftItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('पहले बोलकर या लिखकर आइटम छांटें।')),
      );
      return;
    }

    final String name = _customerNameCtrl.text.trim().isEmpty
        ? 'नकद ग्राहक'
        : _customerNameCtrl.text.trim();
    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final bill = SavedBill(
      id: '${now.millisecondsSinceEpoch}',
      customerName: name,
      isUdhaar: _isUdhaar,
      items: List.from(_draftItems),
      grandTotal: _draftTotal,
      createdAtText: stamp,
    );

    setState(() {
      _savedBills.insert(0, bill);
      _draftItems.clear();
      _promptCtrl.clear();
      _isUdhaar = false;
    });

    await _saveBills();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$name के नाम से ₹${bill.grandTotal.toStringAsFixed(0)} का बिल सेव हो गया!',
        ),
      ),
    );
  }

  /// सेटिंग्स शीट: आइटम लिस्ट + सेव बिल + नाम के हिसाब से उधारी खाता
  void _openSettingsSheet() {
    final itemNameCtrl = TextEditingController();
    final itemRateCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1F20),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            // नाम के हिसाब से उधार व कुल हिसाब जोड़ें
            final Map nameUdhaarMap = {};
            final Map nameAllMap = {};
            double grandUdhaar = 0;

            for (final b in _savedBills) {
              final sb = b as SavedBill;
              nameAllMap[sb.customerName] =
                  ((nameAllMap[sb.customerName] as double?) ?? 0) +
                      sb.grandTotal;
              if (sb.isUdhaar) {
                nameUdhaarMap[sb.customerName] =
                    ((nameUdhaarMap[sb.customerName] as double?) ?? 0) +
                        sb.grandTotal;
                grandUdhaar += sb.grandTotal;
              }
            }

            final rateKeys = _savedRates.keys.toList();
            final customerNames = nameAllMap.keys.toList();

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.82,
              minChildSize: 0.5,
              maxChildSize: 0.94,
              builder: (_, scrollController) {
                return ListView(
                  controller: scrollController,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    14,
                    16,
                    MediaQuery.of(ctx).viewInsets.bottom + 24,
                  ),
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade600,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'सेटिंग्स • लिस्ट, सेव बिल व नाम-वार उधारी',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 1. आइटम व रेट लिस्ट बनाने की जगह
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF282A2C),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '1. आइटम व रेट लिस्ट (इन्हीं से छंटाई होगी)',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFA8C7FA),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: itemNameCtrl,
                                  decoration: const InputDecoration(
                                    hintText: 'आइटम नाम (जैसे: आम)',
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 86,
                                child: TextField(
                                  controller: itemRateCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    hintText: 'रेट ₹',
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed: () async {
                                  final k = itemNameCtrl.text.trim().toLowerCase();
                                  final v = double.tryParse(
                                      itemRateCtrl.text.trim());
                                  if (k.isNotEmpty && v != null && v > 0) {
                                    _savedRates[k] = v;
                                    itemNameCtrl.clear();
                                    itemRateCtrl.clear();
                                    await _saveRates();
                                    setSheetState(() {});
                                    setState(() {});
                                  }
                                },
                                child: const Text('जोड़ें'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ...rateKeys.map((k) {
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('$k'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '₹${_savedRates[k]}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                    ),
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

                    // 2. नाम के हिसाब से उधारी खाता
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF282A2C),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                '2. नाम के हिसाब से उधारी खाता',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFA8C7FA),
                                ),
                              ),
                              Text(
                                'कुल उधार: ₹${grandUdhaar.toStringAsFixed(0)}',
                                style: const TextStyle(
                                  color: Colors.amberAccent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (customerNames.isEmpty)
                            const Text(
                              'अभी कोई नाम सेव नहीं है।',
                              style: TextStyle(color: Colors.grey, fontSize: 12),
                            )
                          else
                            ...customerNames.map((n) {
                              final due = (nameUdhaarMap[n] as double?) ?? 0;
                              final tot = (nameAllMap[n] as double?) ?? 0;
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  '$n',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  'कुल बिल: ₹${tot.toStringAsFixed(0)}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                trailing: Text(
                                  due > 0
                                      ? 'उधार ₹${due.toStringAsFixed(0)}'
                                      : 'क्लियर',
                                  style: TextStyle(
                                    color: due > 0
                                        ? Colors.amberAccent
                                        : Colors.greenAccent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // 3. कितने बिल सेव हो गए और पूरी लिस्ट
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF282A2C),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '3. सेव हुए बिल (कुल ${_savedBills.length} बिल सेव)',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFA8C7FA),
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (_savedBills.isEmpty)
                            const Text(
                              'कोई बिल सेव नहीं है।',
                              style: TextStyle(color: Colors.grey, fontSize: 12),
                            )
                          else
                            ...List.generate(_savedBills.length, (i) {
                              final bill = _savedBills[i] as SavedBill;
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  '${bill.customerName} • ₹${bill.grandTotal.toStringAsFixed(0)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  '${bill.isUdhaar ? "उधार" : "नकद"} • ${bill.items.length} आइटम • ${bill.createdAtText}',
                                  style: const TextStyle(fontSize: 11),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.share, size: 18),
                                      onPressed: () =>
                                          Share.share(_formatReceipt(bill)),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        size: 18,
                                      ),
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
        backgroundColor: const Color(0xFF131314),
        elevation: 0,
        title: const Text(
          'Gemini Bill',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 19),
        ),
        actions: [
          IconButton(
            tooltip: 'सेटिंग्स (लिस्ट, बिल व उधारी)',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettingsSheet,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              children: [
                // Gemini जैसा स्वागत/निर्देश कार्ड
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1F20),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'क्या हिसाब बनाना है?',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFA8C7FA),
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'लंबा वाक्य बोलें या लिखें—सेटिंग्स की लिस्ट से आइटम छंटेंगे, सेव रेट से टोटल बनेगा, और नाम के हिसाब से सेव होंगे।',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                if (_draftItems.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1F20),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _customerNameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'ग्राहक / व्यक्ति का नाम',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            FilterChip(
                              label: Text(_isUdhaar ? 'उधार' : 'नकद'),
                              selected: _isUdhaar,
                              onSelected: (v) => setState(() => _isUdhaar = v),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ...List.generate(_draftItems.length, (idx) {
                          final it = _draftItems[idx] as BillLineItem;
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${it.name} (${it.qty} ${it.unit} × ₹${it.rate.toStringAsFixed(0)})',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '₹${it.total.toStringAsFixed(0)}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFFA8C7FA),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () =>
                                      setState(() => _draftItems.removeAt(idx)),
                                ),
                              ],
                            ),
                          );
                        }),
                        const Divider(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'कुल योग: ₹${_draftTotal.toStringAsFixed(0)}',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            FilledButton.icon(
                              onPressed: _saveBillByName,
                              icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                              label: const Text('नाम से सेव करें'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          // Gemini जैसा नीचे का गोल-किनारे वाला प्रॉम्प्ट बार + माइक
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
            color: const Color(0xFF131314),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1F20),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _promptCtrl,
                      decoration: const InputDecoration(
                        hintText: 'बोलें या लिखें (जैसे: 2 किलो आम, 3 किलो सेब, नाम रमेश उधार)...',
                        border: InputBorder.none,
                      ),
                      onSubmitted: _processPrompt,
                    ),
                  ),
                  IconButton(
                    tooltip: 'माइक से बोलें',
                    icon: Icon(
                      _isListening ? Icons.stop_circle : Icons.mic_none,
                      color: _isListening
                          ? Colors.redAccent
                          : const Color(0xFFA8C7FA),
                    ),
                    onPressed: _toggleVoice,
                  ),
                  IconButton(
                    tooltip: 'छांटकर बिल बनाएं',
                    icon: const Icon(Icons.send_rounded, color: Color(0xFFA8C7FA)),
                    onPressed: () => _processPrompt(_promptCtrl.text),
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
