import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BolkarBillApp());
}

class BolkarBillApp extends StatelessWidget {
  const BolkarBillApp({super.key});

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
        scaffoldBackgroundColor: const Color(0xFF0C1210),
      ),
      home: const VoiceBillHomeScreen(),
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
      unit: map['unit'] as String? ?? 'नग',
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

/// आवाज़ के वाक्य से आइटम, मात्रा, यूनिट, रेट, ग्राहक और नकद/उधार निकालने वाला पार्सर
class VoiceBillParser {
  static String _normalizeHindiNumbers(String input) {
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

  static Map parseSpeech(String rawSpeech, Map savedRates) {
    final cleaned = _normalizeHindiNumbers(rawSpeech);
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

    // कॉमा, 'और', 'तथा', 'and' से अलग-अलग आइटम तोड़ें
    final parts = cleaned.split(RegExp(r',|\bऔर\b|\bतथा\b|\band\b|\bप्लस\b'));
    final List items = [];

    for (final rawPart in parts) {
      final part = rawPart.trim();
      if (part.isEmpty) continue;
      if (part.startsWith('ग्राहक') ||
          part.startsWith('नाम') ||
          part.startsWith('customer') ||
          part == 'उधार' ||
          part == 'नकद') {
        continue;
      }

      final numMatches = RegExp(r'(\d+(?:\.\d+)?)').allMatches(part).toList();
      if (numMatches.isEmpty) continue;

      double qty = double.tryParse(numMatches.first.group(1) ?? '1') ?? 1;
      double rate = 0;
      if (numMatches.length >= 2) {
        rate = double.tryParse(numMatches[1].group(1) ?? '0') ?? 0;
      }

      String unit = 'नग';
      if (part.contains('किलो') || part.contains('kg') || part.contains('kilo')) {
        unit = 'किलो';
      } else if (part.contains('दर्जन') || part.contains('dozen')) {
        unit = 'दर्जन';
      } else if (part.contains('पेटी') || part.contains('box') || part.contains('crate')) {
        unit = 'पेटी';
      } else if (part.contains('ग्राम') || part.contains('gm')) {
        unit = 'ग्राम';
      } else if (part.contains('लीटर') || part.contains('liter')) {
        unit = 'लीटर';
      }

      // संख्या और फालतू शब्द हटाकर सामान का नाम निकालें
      String itemName = part
          .replaceAll(RegExp(r'\d+(?:\.\d+)?'), ' ')
          .replaceAll(
            RegExp(
              r'\b(किलो|kg|kilo|दर्जन|dozen|पेटी|box|crate|ग्राम|gm|लीटर|liter|रुपये|रुपए|rupees|rs|₹|का|की|के|भाव|रेट|rate|हिसाब|से|उधार|बाकी|नकद|ग्राहक|नाम)\b',
            ),
            ' ',
          )
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      if (itemName.isEmpty) {
        itemName = 'सामान';
      }

      // अगर यूज़र ने रेट नहीं बोला तो दुकान की सेव रेट लिस्ट से उठाएँ
      if (rate <= 0) {
        savedRates.forEach((k, v) {
          if (itemName.contains(k.toString().toLowerCase())) {
            rate = (v as num).toDouble();
          }
        });
      }

      // अगर केवल 1 संख्या बोली गई और वह 30 से बड़ी है (जैसे "आम 120 रुपये"), तो 1 नग × 120 मानें
      if (numMatches.length == 1 && qty >= 30 && rate == 0) {
        rate = qty;
        qty = 1;
      }

      items.add(
        BillLineItem(
          name: itemName,
          qty: qty,
          unit: unit,
          rate: rate,
        ),
      );
    }

    return {
      'customerName': customerName,
      'isUdhaar': isUdhaar,
      'items': items,
    };
  }
}

class VoiceBillHomeScreen extends StatefulWidget {
  const VoiceBillHomeScreen({super.key});

  @override
  State createState() {
    return _VoiceBillHomeScreenState();
  }
}

class _VoiceBillHomeScreenState extends State {
  static const String _billsKey = 'bolkar_bills_v1';
  static const String _ratesKey = 'bolkar_saved_rates_v1';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _manualVoiceCtrl = TextEditingController();
  final TextEditingController _customerCtrl =
      TextEditingController(text: 'नकद ग्राहक');

  bool _speechReady = false;
  bool _isListening = false;
  String _spokenWords = '';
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
    _initAll();
  }

  @override
  void dispose() {
    _speech.stop();
    _manualVoiceCtrl.dispose();
    _customerCtrl.dispose();
    super.dispose();
  }

  Future _initAll() async {
    final prefs = await SharedPreferences.getInstance();
    final billsRaw = prefs.getString(_billsKey);
    if (billsRaw != null && billsRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(billsRaw) as List;
        _savedBills = decoded.map((e) => SavedBill.fromMap(e as Map)).toList();
      } catch (_) {}
    }

    final ratesRaw = prefs.getString(_ratesKey);
    if (ratesRaw != null && ratesRaw.isNotEmpty) {
      try {
        _savedRates = Map.from(jsonDecode(ratesRaw) as Map);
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

  Future _saveBillsToDisk() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _billsKey,
      jsonEncode(_savedBills.map((e) => (e as SavedBill).toMap()).toList()),
    );
  }

  Future _saveRatesToDisk() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ratesKey, jsonEncode(_savedRates));
  }

  Future _toggleMic() async {
    if (!_speechReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'माइक तैयार नहीं है—नीचे बॉक्स में बोलकर/कीबोर्ड माइक से भी लिख सकते हैं।',
          ),
        ),
      );
      return;
    }

    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      if (_spokenWords.trim().isNotEmpty) {
        _applyParsedText(_spokenWords);
      }
      return;
    }

    setState(() {
      _isListening = true;
      _spokenWords = '';
    });

    await _speech.listen(
      localeId: 'hi_IN',
      listenFor: const Duration(seconds: 25),
      pauseFor: const Duration(seconds: 4),
      onResult: (result) {
        setState(() {
          _spokenWords = result.recognizedWords;
          _manualVoiceCtrl.text = _spokenWords;
        });
        if (result.finalResult) {
          setState(() => _isListening = false);
          _applyParsedText(result.recognizedWords);
        }
      },
    );
  }

  void _applyParsedText(String text) {
    if (text.trim().isEmpty) return;
    final parsed = VoiceBillParser.parseSpeech(text, _savedRates);
    final newItems = parsed['items'] as List;

    setState(() {
      _customerCtrl.text = parsed['customerName'] as String;
      _isUdhaar = parsed['isUdhaar'] as bool;
      if (newItems.isNotEmpty) {
        _draftItems.addAll(newItems);
      }
    });

    if (newItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'मात्रा और रेट साफ़ नहीं मिला—जैसे बोलें: "5 किलो आम 120 रुपये"',
          ),
        ),
      );
    }
  }

  double get _draftGrandTotal {
    double sum = 0;
    for (final item in _draftItems) {
      sum += (item as BillLineItem).total;
    }
    return sum;
  }

  String _formatBillReceipt(SavedBill bill) {
    final buffer = StringBuffer();
    buffer.writeln('🧾 *पक्का / कच्चा बिल*');
    buffer.writeln('ग्राहक: ${bill.customerName}');
    buffer.writeln('भुगतान: ${bill.isUdhaar ? "उधार (बाकी)" : "नकद (Cash)"}');
    buffer.writeln('समय: ${bill.createdAtText}');
    buffer.writeln('------------------------');
    for (int i = 0; i < bill.items.length; i++) {
      final it = bill.items[i] as BillLineItem;
      buffer.writeln(
        '${i + 1}. ${it.name} (${it.qty} ${it.unit} × ₹${it.rate.toStringAsFixed(0)}) = ₹${it.total.toStringAsFixed(0)}',
      );
    }
    buffer.writeln('------------------------');
    buffer.writeln('*कुल योग: ₹${bill.grandTotal.toStringAsFixed(0)}*');
    return buffer.toString();
  }

  Future _confirmAndSaveBill() async {
    if (_draftItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('बिल में कम से कम 1 आइटम जोड़ें।')),
      );
      return;
    }

    final now = DateTime.now();
    final timeStr =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final bill = SavedBill(
      id: '${now.millisecondsSinceEpoch}',
      customerName: _customerCtrl.text.trim().isEmpty
          ? 'नकद ग्राहक'
          : _customerCtrl.text.trim(),
      isUdhaar: _isUdhaar,
      items: List.from(_draftItems),
      grandTotal: _draftGrandTotal,
      createdAtText: timeStr,
    );

    setState(() {
      _savedBills.insert(0, bill);
      _draftItems.clear();
      _spokenWords = '';
      _manualVoiceCtrl.clear();
      _customerCtrl.text = 'नकद ग्राहक';
      _isUdhaar = false;
    });

    await _saveBillsToDisk();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '₹${bill.grandTotal.toStringAsFixed(0)} का बिल सेव हो गया!',
        ),
      ),
    );
  }

  void _editOrAddItemDialog({int? editIndex}) {
    final existing =
        editIndex != null ? _draftItems[editIndex] as BillLineItem : null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final qtyCtrl =
        TextEditingController(text: existing != null ? '${existing.qty}' : '1');
    final rateCtrl = TextEditingController(
        text: existing != null ? '${existing.rate}' : '');
    String selectedUnit = existing?.unit ?? 'किलो';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text(editIndex == null ? 'आइटम जोड़ें' : 'आइटम सुधारें'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'सामान का नाम'),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: qtyCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'मात्रा'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        DropdownButton(
                          value: selectedUnit,
                          items: ['किलो', 'नग', 'दर्जन', 'पेटी', 'ग्राम', 'लीटर']
                              .map((u) =>
                                  DropdownMenuItem(value: u, child: Text(u)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setDialogState(() => selectedUnit = v as String);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: rateCtrl,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'रेट (₹ प्रति यूनिट)'),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('रद्द करें'),
                ),
                ElevatedButton(
                  onPressed: () {
                    final n = nameCtrl.text.trim();
                    final q = double.tryParse(qtyCtrl.text.trim()) ?? 1;
                    final r = double.tryParse(rateCtrl.text.trim()) ?? 0;
                    if (n.isEmpty) return;

                    final updated = BillLineItem(
                      name: n,
                      qty: q,
                      unit: selectedUnit,
                      rate: r,
                    );
                    setState(() {
                      if (editIndex == null) {
                        _draftItems.add(updated);
                      } else {
                        _draftItems[editIndex] = updated;
                      }
                    });
                    Navigator.pop(ctx);
                  },
                  child: const Text('ठीक है'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openRateListSheet() {
    final itemCtrl = TextEditingController();
    final rateCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final keys = _savedRates.keys.toList();
            return Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'दुकान की फिक्स रेट लिस्ट (रेट न बोलने पर काम आएगी)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: itemCtrl,
                          decoration: const InputDecoration(
                            hintText: 'सामान (जैसे: आम)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 90,
                        child: TextField(
                          controller: rateCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            hintText: 'रेट ₹',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () async {
                          final k = itemCtrl.text.trim().toLowerCase();
                          final v = double.tryParse(rateCtrl.text.trim());
                          if (k.isNotEmpty && v != null && v > 0) {
                            _savedRates[k] = v;
                            itemCtrl.clear();
                            rateCtrl.clear();
                            await _saveRatesToDisk();
                            setModalState(() {});
                            setState(() {});
                          }
                        },
                        child: const Text('सेव'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 200,
                    child: ListView.builder(
                      itemCount: keys.length,
                      itemBuilder: (_, i) {
                        final k = keys[i];
                        return ListTile(
                          dense: true,
                          title: Text('$k'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('₹${_savedRates[k]}'),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18),
                                onPressed: () async {
                                  _savedRates.remove(k);
                                  await _saveRatesToDisk();
                                  setModalState(() {});
                                  setState(() {});
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    double totalUdhaar = 0;
    for (final b in _savedBills) {
      final sb = b as SavedBill;
      if (sb.isUdhaar) totalUdhaar += sb.grandTotal;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'बोलकर बिल बनाओ',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
            Text(
              'बोलो → कन्फ़र्म करो → WhatsApp शेयर',
              style: TextStyle(fontSize: 12, color: Colors.greenAccent),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'दुकान रेट लिस्ट',
            icon: const Icon(Icons.price_change_outlined),
            onPressed: _openRateListSheet,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
        children: [
          // 1. बोलने वाला बड़ा कार्ड
          Card(
            color: const Color(0xFF15221C),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  GestureDetector(
                    onTap: _toggleMic,
                    child: CircleAvatar(
                      radius: 34,
                      backgroundColor:
                          _isListening ? Colors.redAccent : Colors.green,
                      child: Icon(
                        _isListening ? Icons.stop : Icons.mic,
                        size: 34,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _isListening
                        ? 'सुन रहा हूँ... बोलें: "5 किलो आम 120 रुपये, ग्राहक रमेश उधार"'
                        : 'माइक दबाकर बोलें (जैसे: 2 किलो सेब 150 रुपये, 3 दर्जन केला 60 रुपये)',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _manualVoiceCtrl,
                          decoration: const InputDecoration(
                            hintText: 'या यहाँ बोलकर/लिखकर "बिल में डालें" दबाएँ',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () =>
                            _applyParsedText(_manualVoiceCtrl.text),
                        child: const Text('बिल में डालें'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 2. कन्फ़र्मेशन कार्ड (गलती रोकने के लिए सेव से पहले जाँच)
          Card(
            color: const Color(0xFF161A24),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'कन्फ़र्मेशन बिल (जाँच कर सेव करें)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.greenAccent,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _editOrAddItemDialog(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('आइटम'),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _customerCtrl,
                          decoration: const InputDecoration(
                            labelText: 'ग्राहक का नाम',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      ChoiceChip(
                        label: Text(_isUdhaar ? 'उधार (बाकी)' : 'नकद'),
                        selected: _isUdhaar,
                        selectedColor: Colors.orange.shade800,
                        onSelected: (v) => setState(() => _isUdhaar = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_draftItems.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        'अभी कोई आइटम नहीं जुड़ा है। ऊपर माइक से बोलें या + आइटम दबाएँ।',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                    )
                  else
                    ...List.generate(_draftItems.length, (idx) {
                      final it = _draftItems[idx] as BillLineItem;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${it.name} (${it.qty} ${it.unit} × ₹${it.rate.toStringAsFixed(0)})',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: it.rate <= 0
                            ? const Text(
                                'रेट 0 है — टैप करके रेट भरें',
                                style: TextStyle(
                                  color: Colors.orangeAccent,
                                  fontSize: 11,
                                ),
                              )
                            : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '₹${it.total.toStringAsFixed(0)}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit, size: 18),
                              onPressed: () =>
                                  _editOrAddItemDialog(editIndex: idx),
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
                        'कुल योग: ₹${_draftGrandTotal.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: Colors.greenAccent,
                        ),
                      ),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _confirmAndSaveBill,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('ठीक है / बिल सेव करें'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          // 3. पुराने बिल और उधार खाता
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'बने हुए बिल व खाता',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              Text(
                'कुल उधार: ₹${totalUdhaar.toStringAsFixed(0)}',
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_savedBills.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('अभी तक कोई बिल सेव नहीं हुआ है।'),
              ),
            )
          else
            ...List.generate(_savedBills.length, (i) {
              final bill = _savedBills[i] as SavedBill;
              return Card(
                color: const Color(0xFF161A24),
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(
                    '${bill.customerName}  •  ₹${bill.grandTotal.toStringAsFixed(0)}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    '${bill.isUdhaar ? "उधार (बाकी)" : "नकद"} • ${bill.items.length} आइटम • ${bill.createdAtText}',
                    style: TextStyle(
                      color: bill.isUdhaar
                          ? Colors.orangeAccent
                          : Colors.greenAccent,
                      fontSize: 12,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'WhatsApp / शेयर',
                        icon: const Icon(Icons.share, color: Colors.greenAccent),
                        onPressed: () {
                          Share.share(_formatBillReceipt(bill));
                        },
                      ),
                      IconButton(
                        tooltip: 'बिल हटाएँ',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          setState(() => _savedBills.removeAt(i));
                          await _saveBillsToDisk();
                        },
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}
