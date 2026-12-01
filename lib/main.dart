import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartVaultApp());
}

class SmartVaultApp extends StatelessWidget {
  const SmartVaultApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smart Doc & Photo Vault',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.indigo,
        scaffoldBackgroundColor: const Color(0xFFF6F7FB),
      ),
      home: const VaultHomeScreen(),
    );
  }
}

enum DocCategory {
  documents('ज़रूरी डॉक्यूमेंट्स', 'पैन, मार्कशीट, जन्मपत्री, ID'),
  bills('बिल और रसीदें', 'दुकान बिल, बिजली/पानी, वारंटी'),
  events('शादी और फ़ंक्शन', 'शादी-ब्याह, परिवार, यादें'),
  others('अन्य काम के फ़ोटो', 'स्क्रीनशॉट, नोट्स, बाकी फ़ोटो');

  final String title;
  final String subtitle;
  const DocCategory(this.title, this.subtitle);
}

class SavedItem {
  final String id;
  final String imagePath;
  DocCategory category;
  String label;
  String subType; // जैसे: पैन कार्ड, मार्कशीट, जन्मपत्री, बिल
  bool isLocked;
  final int createdAtMs;

  SavedItem({
    required this.id,
    required this.imagePath,
    required this.category,
    required this.label,
    required this.subType,
    this.isLocked = false,
    required this.createdAtMs,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'imagePath': imagePath,
        'category': category.name,
        'label': label,
        'subType': subType,
        'isLocked': isLocked,
        'createdAtMs': createdAtMs,
      };

  factory SavedItem.fromMap(Map<String, dynamic> map) {
    final catName = map['category'] as String? ?? DocCategory.others.name;
    final matchedCat = DocCategory.values.firstWhere(
      (e) => e.name == catName,
      orElse: () => DocCategory.others,
    );
    return SavedItem(
      id: map['id'] as String,
      imagePath: map['imagePath'] as String,
      category: matchedCat,
      label: map['label'] as String? ?? 'बिना नाम',
      subType: map['subType'] as String? ?? 'सामान्य',
      isLocked: map['isLocked'] as bool? ?? false,
      createdAtMs: map['createdAtMs'] as int? ?? 0,
    );
  }
}

class SmartClassifier {
  static Map<String, dynamic> guessFromHint(String hintText) {
    final text = hintText.toLowerCase().trim();

    if (text.contains('pan') || text.contains('पैन')) {
      return {
        'category': DocCategory.documents,
        'subType': 'पैन कार्ड',
        'label': hintText.trim().isEmpty ? 'पैन कार्ड' : hintText.trim(),
      };
    }
    if (text.contains('aadhaar') ||
        text.contains('aadhar') ||
        text.contains('आधार')) {
      return {
        'category': DocCategory.documents,
        'subType': 'ID कार्ड',
        'label': hintText.trim().isEmpty ? 'पहचान पत्र (ID)' : hintText.trim(),
      };
    }
    if (text.contains('marksheet') ||
        text.contains('marks') ||
        text.contains('मार्कशीट') ||
        text.contains('रिजल्ट') ||
        text.contains('certificate') ||
        text.contains('सर्टिफिकेट')) {
      return {
        'category': DocCategory.documents,
        'subType': 'मार्कशीट',
        'label': hintText.trim().isEmpty ? 'मार्कशीट / सर्टिफिकेट' : hintText.trim(),
      };
    }
    if (text.contains('janampatri') ||
        text.contains('जन्मपत्री') ||
        text.contains('kundli') ||
        text.contains('कुंडली') ||
        text.contains('birth') ||
        text.contains('जन्म')) {
      return {
        'category': DocCategory.documents,
        'subType': 'जन्मपत्री',
        'label': hintText.trim().isEmpty ? 'जन्मपत्री' : hintText.trim(),
      };
    }
    if (text.contains('bill') ||
        text.contains('invoice') ||
        text.contains('receipt') ||
        text.contains('बिल') ||
        text.contains('रसीद') ||
        text.contains('पर्ची')) {
      return {
        'category': DocCategory.bills,
        'subType': 'बिल / रसीद',
        'label': hintText.trim().isEmpty ? 'बिल / रसीद' : hintText.trim(),
      };
    }
    if (text.contains('shaadi') ||
        text.contains('wedding') ||
        text.contains('शादी') ||
        text.contains('ब्याह') ||
        text.contains('marriage') ||
        text.contains('फंक्शन') ||
        text.contains('party')) {
      return {
        'category': DocCategory.events,
        'subType': 'शादी / इवेंट',
        'label': hintText.trim().isEmpty ? 'शादी / फ़ंक्शन फ़ोटो' : hintText.trim(),
      };
    }

    return {
      'category': DocCategory.others,
      'subType': 'अन्य',
      'label': hintText.trim().isEmpty ? 'सेव किया गया फ़ोटो' : hintText.trim(),
    };
  }
}

class VaultHomeScreen extends StatefulWidget {
  const VaultHomeScreen({super.key});

  @override
  State<VaultHomeScreen> createState() => _VaultHomeScreenState();
}

class _VaultHomeScreenState extends State<VaultHomeScreen> {
  static const String _storageKey = 'zero_server_vault_items_v1';
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _searchController = TextEditingController();

  List<SavedItem> _items = [];
  bool _isLoading = true;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadItems() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final List decoded = jsonDecode(raw) as List;
        _items = decoded
            .map((e) => SavedItem.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList();
      } catch (_) {
        _items = [];
      }
    }
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _saveItems() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_items.map((e) => e.toMap()).toList());
    await prefs.setString(_storageKey, encoded);
  }

  Future<void> _pickAndAddPhoto({
    required ImageSource source,
    DocCategory? presetCategory,
  }) async {
    try {
      if (source == ImageSource.gallery) {
        final List<XFile> pickedFiles = await _picker.pickMultiImage(imageQuality: 85);
        if (pickedFiles.isEmpty) return;

        for (final file in pickedFiles) {
          if (!mounted) return;
          await _openTagDialogForPath(
            path: file.path,
            presetCategory: presetCategory,
          );
        }
      } else {
        final XFile? photo = await _picker.pickImage(
          source: ImageSource.camera,
          imageQuality: 85,
        );
        if (photo == null || !mounted) return;
        await _openTagDialogForPath(
          path: photo.path,
          presetCategory: presetCategory,
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('फ़ोटो चुनने में दिक्कत आई: $e')),
      );
    }
  }

  Future<void> _openTagDialogForPath({
    required String path,
    DocCategory? presetCategory,
  }) async {
    final hintController = TextEditingController();
    DocCategory selectedCategory = presetCategory ?? DocCategory.documents;
    String selectedSubType = _defaultSubTypeForCategory(selectedCategory);
    bool isLocked = selectedCategory == DocCategory.documents;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text('फ़ोटो की कैटेगरी और नाम तय करें'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        File(path),
                        height: 140,
                        width: double.infinity,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          height: 120,
                          color: Colors.grey.shade200,
                          alignment: Alignment.center,
                          child: const Text('प्रीव्यू उपलब्ध नहीं'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: hintController,
                      decoration: const InputDecoration(
                        labelText: 'नाम / कीवर्ड (जैसे: पैन, मार्कशीट, जन्मपत्री, बिल)',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (val) {
                        final guessed = SmartClassifier.guessFromHint(val);
                        setDialogState(() {
                          selectedCategory = guessed['category'] as DocCategory;
                          selectedSubType = guessed['subType'] as String;
                          isLocked = selectedCategory == DocCategory.documents;
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<DocCategory>(
                      value: selectedCategory,
                      decoration: const InputDecoration(
                        labelText: 'कैटेगरी चुनें',
                        border: OutlineInputBorder(),
                      ),
                      items: DocCategory.values
                          .map(
                            (cat) => DropdownMenuItem(
                              value: cat,
                              child: Text(cat.title),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            selectedCategory = val;
                            selectedSubType = _defaultSubTypeForCategory(val);
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: selectedSubType,
                      decoration: const InputDecoration(
                        labelText: 'प्रकार (1-क्लिक फ़िल्टर के लिए)',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        'पैन कार्ड',
                        'ID कार्ड',
                        'मार्कशीट',
                        'जन्मपत्री',
                        'बिल / रसीद',
                        'शादी / इवेंट',
                        'अन्य',
                      ]
                          .map(
                            (t) => DropdownMenuItem(
                              value: t,
                              child: Text(t),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedSubType = val);
                        }
                      },
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('प्राइवेट लॉक मार्क करें'),
                      value: isLocked,
                      onChanged: (v) => setDialogState(() => isLocked = v),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('रद्द करें'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('सेव करें'),
                ),
              ],
            );
          },
        );
      },
    );

    if (saved == true) {
      final typedName = hintController.text.trim();
      final finalLabel = typedName.isEmpty ? selectedSubType : typedName;
      final newItem = SavedItem(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        imagePath: path,
        category: selectedCategory,
        label: finalLabel,
        subType: selectedSubType,
        isLocked: isLocked,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      setState(() {
        _items.insert(0, newItem);
      });
      await _saveItems();
    }
    hintController.dispose();
  }

  String _defaultSubTypeForCategory(DocCategory cat) {
    switch (cat) {
      case DocCategory.documents:
        return 'ID कार्ड';
      case DocCategory.bills:
        return 'बिल / रसीद';
      case DocCategory.events:
        return 'शादी / इवेंट';
      case DocCategory.others:
        return 'अन्य';
    }
  }

  int _countForCategory(DocCategory cat) =>
      _items.where((item) => item.category == cat).length;

  List<SavedItem> get _searchResults {
    if (_searchQuery.trim().isEmpty) return [];
    final q = _searchQuery.toLowerCase().trim();
    return _items.where((item) {
      return item.label.toLowerCase().contains(q) ||
          item.subType.toLowerCase().contains(q) ||
          item.category.title.toLowerCase().contains(q);
    }).toList();
  }

  void _openCategoryScreen(DocCategory category) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CategoryItemsScreen(
          category: category,
          items: _items.where((e) => e.category == category).toList(),
          onAddPhoto: () => _pickAndAddPhoto(
            source: ImageSource.gallery,
            presetCategory: category,
          ),
          onUpdateItem: (updated) async {
            final idx = _items.indexWhere((e) => e.id == updated.id);
            if (idx != -1) {
              setState(() => _items[idx] = updated);
              await _saveItems();
            }
          },
          onDeleteItem: (id) async {
            setState(() => _items.removeWhere((e) => e.id == id));
            await _saveItems();
          },
        ),
      ),
    ).then((_) => setState(() {}));
  }

  void _openViewer(SavedItem item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ItemViewerScreen(
          item: item,
          onUpdate: (updated) async {
            final idx = _items.indexWhere((e) => e.id == updated.id);
            if (idx != -1) {
              setState(() => _items[idx] = updated);
              await _saveItems();
            }
          },
          onDelete: (id) async {
            setState(() => _items.removeWhere((e) => e.id == id));
            await _saveItems();
          },
        ),
      ),
    ).then((_) => setState(() {}));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'स्मार्ट डॉक्यूमेंट और फ़ोटो वॉल्ट',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            Text(
              '100% ऑफ़लाइन • ज़ीरो सर्वर खर्च',
              style: TextStyle(fontSize: 12, color: Colors.green),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'कैमरा से जोड़ें',
            icon: const Icon(Icons.camera_alt_outlined),
            onPressed: () => _pickAndAddPhoto(source: ImageSource.camera),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'सर्च करें: पैन, मार्कशीट, जन्मपत्री, बिल, शादी...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
                const SizedBox(height: 14),
                if (_searchQuery.trim().isNotEmpty) ...[
                  Text(
                    'सर्च नतीजे (${_searchResults.length})',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 8),
                  if (_searchResults.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('इस नाम या कीवर्ड से कोई फ़ोटो/डॉक्यूमेंट नहीं मिला।'),
                      ),
                    )
                  else
                    ..._searchResults.map(
                      (item) => Card(
                        child: ListTile(
                          leading: const Icon(Icons.insert_drive_file_outlined),
                          title: Text(item.label),
                          subtitle: Text('${item.category.title} • ${item.subType}'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _openViewer(item),
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                const Text(
                  'एक क्लिक में कैटेगरी खोलें',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 10),
                ...DocCategory.values.map((cat) {
                  final count = _countForCategory(cat);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _openCategoryScreen(cat),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor: Colors.indigo.shade50,
                                child: Icon(
                                  _iconForCategory(cat),
                                  color: Colors.indigo,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      cat.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      cat.subtitle,
                                      style: TextStyle(
                                        color: Colors.grey.shade600,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.indigo.shade50,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  '$count',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.indigo,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),
                const Text(
                  'हाल ही में जोड़े गए',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 8),
                if (_items.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(18),
                      child: Text(
                        'अभी कोई आइटम सेव नहीं है। नीचे "+ फ़ोटो जोड़ें" दबाकर पैन कार्ड, मार्कशीट, जन्मपत्री या बिल जोड़ें।',
                      ),
                    ),
                  )
                else
                  ..._items.take(5).map(
                        (item) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.file(
                                File(item.imagePath),
                                width: 48,
                                height: 48,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(Icons.image),
                              ),
                            ),
                            title: Text(item.label),
                            subtitle: Text('${item.subType} • ${item.category.title}'),
                            trailing: item.isLocked
                                ? const Icon(Icons.lock_outline, size: 18)
                                : const Icon(Icons.chevron_right),
                            onTap: () => _openViewer(item),
                          ),
                        ),
                      ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _pickAndAddPhoto(source: ImageSource.gallery),
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('फ़ोटो जोड़ें'),
      ),
    );
  }

  IconData _iconForCategory(DocCategory cat) {
    switch (cat) {
      case DocCategory.documents:
        return Icons.badge_outlined;
      case DocCategory.bills:
        return Icons.receipt_long_outlined;
      case DocCategory.events:
        return Icons.celebration_outlined;
      case DocCategory.others:
        return Icons.photo_library_outlined;
    }
  }
}

class CategoryItemsScreen extends StatefulWidget {
  final DocCategory category;
  final List<SavedItem> items;
  final Future<void> Function() onAddPhoto;
  final Future<void> Function(SavedItem) onUpdateItem;
  final Future<void> Function(String) onDeleteItem;

  const CategoryItemsScreen({
    super.key,
    required this.category,
    required this.items,
    required this.onAddPhoto,
    required this.onUpdateItem,
    required this.onDeleteItem,
  });

  @override
  State<CategoryItemsScreen> createState() => _CategoryItemsScreenState();
}

class _CategoryItemsScreenState extends State<CategoryItemsScreen> {
  late List<SavedItem> _localItems;
  String _selectedSubType = 'सब';

  @override
  void initState() {
    super.initState();
    _localItems = List.from(widget.items);
  }

  List<String> get _filterChips {
    final set = <String>{'सब'};
    for (final item in _localItems) {
      set.add(item.subType);
    }
    return set.toList();
  }

  List<SavedItem> get _filteredItems {
    if (_selectedSubType == 'सब') return _localItems;
    return _localItems.where((e) => e.subType == _selectedSubType).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.category.title),
      ),
      body: Column(
        children: [
          SizedBox(
            height: 52,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              scrollDirection: Axis.horizontal,
              itemCount: _filterChips.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final chip = _filterChips[index];
                final active = chip == _selectedSubType;
                return ChoiceChip(
                  label: Text(chip),
                  selected: active,
                  onSelected: (_) => setState(() => _selectedSubType = chip),
                );
              },
            ),
          ),
          Expanded(
            child: _filteredItems.isEmpty
                ? const Center(child: Text('इस फ़ोल्डर में अभी कोई आइटम नहीं है।'))
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 0.82,
                    ),
                    itemCount: _filteredItems.length,
                    itemBuilder: (context, index) {
                      final item = _filteredItems[index];
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ItemViewerScreen(
                                  item: item,
                                  onUpdate: (updated) async {
                                    await widget.onUpdateItem(updated);
                                    setState(() {
                                      final i = _localItems.indexWhere(
                                        (e) => e.id == updated.id,
                                      );
                                      if (i != -1) _localItems[i] = updated;
                                    });
                                  },
                                  onDelete: (id) async {
                                    await widget.onDeleteItem(id);
                                    setState(() {
                                      _localItems.removeWhere((e) => e.id == id);
                                    });
                                  },
                                ),
                              ),
                            );
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Image.file(
                                  File(item.imagePath),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const Center(
                                    child: Icon(Icons.broken_image_outlined),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      item.subType,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          await widget.onAddPhoto();
          if (!mounted) return;
          Navigator.pop(context);
        },
        child: const Icon(Icons.add),
      ),
    );
  }
}

class ItemViewerScreen extends StatefulWidget {
  final SavedItem item;
  final Future<void> Function(SavedItem) onUpdate;
  final Future<void> Function(String) onDelete;

  const ItemViewerScreen({
    super.key,
    required this.item,
    required this.onUpdate,
    required this.onDelete,
  });

  @override
  State<ItemViewerScreen> createState() => _ItemViewerScreenState();
}

class _ItemViewerScreenState extends State<ItemViewerScreen> {
  late SavedItem _current;

  @override
  void initState() {
    super.initState();
    _current = SavedItem(
      id: widget.item.id,
      imagePath: widget.item.imagePath,
      category: widget.item.category,
      label: widget.item.label,
      subType: widget.item.subType,
      isLocked: widget.item.isLocked,
      createdAtMs: widget.item.createdAtMs,
    );
  }

  Future<void> _renameDialog() async {
    final ctrl = TextEditingController(text: _current.label);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('नाम बदलें'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('रद्द करें'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('सेव करें'),
          ),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      setState(() => _current.label = ctrl.text.trim());
      await widget.onUpdate(_current);
    }
    ctrl.dispose();
  }

  Future<void> _sharePhoto() async {
    final file = File(_current.imagePath);
    if (!await file.exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('फ़ाइल फ़ोन में नहीं मिली।')),
      );
      return;
    }
    await Share.shareXFiles(
      [XFile(_current.imagePath)],
      text: _current.label,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(_current.label),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'नाम बदलें',
            onPressed: _renameDialog,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'हटाएँ',
            onPressed: () async {
              await widget.onDelete(_current.id);
              if (mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              child: Center(
                child: Image.file(
                  File(_current.imagePath),
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Text(
                    'फ़ोटो लोड नहीं हो सका',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
          Container(
            color: const Color(0xFF18191C),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                TextButton.icon(
                  onPressed: _sharePhoto,
                  icon: const Icon(Icons.share, color: Colors.white),
                  label: const Text('शेयर करें', style: TextStyle(color: Colors.white)),
                ),
                TextButton.icon(
                  onPressed: () async {
                    setState(() => _current.isLocked = !_current.isLocked);
                    await widget.onUpdate(_current);
                  },
                  icon: Icon(
                    _current.isLocked ? Icons.lock : Icons.lock_open,
                    color: Colors.amber,
                  ),
                  label: Text(
                    _current.isLocked ? 'लॉक है' : 'अनलॉक',
                    style: const TextStyle(color: Colors.white),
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
