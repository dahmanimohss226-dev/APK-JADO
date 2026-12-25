import 'package:flutter/material.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../models/quran_models.dart';
import '../services/progress_store.dart';
import '../theme/app_theme.dart';
import '../widgets/missing_font_notice.dart';

sealed class _ReaderItem {
  const _ReaderItem(this.surah);
  final Surah surah;
}

class _SurahHeaderItem extends _ReaderItem {
  const _SurahHeaderItem(super.surah);
}

class _BasmalaItem extends _ReaderItem {
  const _BasmalaItem(super.surah);
}

class _VerseItem extends _ReaderItem {
  const _VerseItem(super.surah, this.verse);
  final Verse verse;
}

/// شاشة القراءة:
/// - الوضع الافتراضي «نص كبير»: قراءة متصلة تلقائياً بين السور بدون خطوط فاصلة بين الآيات،
///   وحجم خط من 26 إلى 70 مع إعادة التفاف النص.
/// - وضع «المصحف»: من page_line بنفس تقسيم الأسطر (حتى 15 سطراً) مع دعم الوضع الأفقي.
/// - أزرار ثابتة >= 72dp: تكبير، تصغير، احفظ موضعي، السابق، الفهرس، التالي.
/// - زر «اذهب إلى علامتي» يظهر عند وجود علامة يدوية للرواية الحالية.
class ReadingScreen extends StatefulWidget {
  const ReadingScreen({
    super.key,
    required this.riwaya,
    required this.surahs,
    required this.allVerses,
    required this.initialSurah,
    required this.pageLines,
    required this.currentPage,
    required this.startAyah,
    this.startVerseId,
    required this.fontSize,
    required this.readingMode,
    required this.fontAvailable,
    required this.palette,
    required this.progressStore,
    required this.bookmark,
    required this.onFontSizeChanged,
    required this.onOpenIndex,
    required this.onOpenSettings,
    required this.onGoToBookmark,
    required this.onBookmarkSaved,
    required this.onPrevPage,
    required this.onNextPage,
  });

  final Riwaya riwaya;
  final List<Surah> surahs; // 114 سورة مرتبة بـ n
  final List<Verse> allVerses; // جميع آيات الرواية مرتبة بـ id
  final Surah initialSurah;
  final List<PageLine> pageLines; // مرتبة بـ line
  final int currentPage;
  final int startAyah;
  final int? startVerseId;
  final double fontSize;
  final ReadingMode readingMode;
  final bool fontAvailable;
  final AppPalette palette;
  final ProgressStore progressStore;
  final ReadingPosition? bookmark;
  final void Function(double newSize) onFontSizeChanged;
  final VoidCallback onOpenIndex;
  final VoidCallback onOpenSettings;
  final VoidCallback onGoToBookmark;
  final void Function(ReadingPosition saved) onBookmarkSaved;
  final VoidCallback? onPrevPage;
  final VoidCallback? onNextPage;

  @override
  State<ReadingScreen> createState() => _ReadingScreenState();
}

class _ReadingScreenState extends State<ReadingScreen>
    with WidgetsBindingObserver {
  final ItemPositionsListener _positions = ItemPositionsListener.create();
  final ItemScrollController _scrollController = ItemScrollController();

  late List<_ReaderItem> _items;
  late Map<int, int> _surahHeaderIndex;
  late Map<int, int> _verseIdToIndex;

  late Surah _currentSurah;
  late int _currentAyah;
  late int _currentPage;
  int? _currentVerseId;
  bool _userScrolled = false;

  bool get _isMushaf =>
      widget.readingMode == ReadingMode.mushaf && widget.riwaya.hasPages;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _buildContinuousItems();
    _syncCurrentFromWidget();
    _positions.itemPositions.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant ReadingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final dataChanged = oldWidget.riwaya.id != widget.riwaya.id ||
        oldWidget.allVerses.length != widget.allVerses.length;
    if (dataChanged) {
      _buildContinuousItems();
    }

    final changedTarget = dataChanged ||
        oldWidget.initialSurah.n != widget.initialSurah.n ||
        oldWidget.currentPage != widget.currentPage ||
        oldWidget.startVerseId != widget.startVerseId ||
        oldWidget.startAyah != widget.startAyah;
    if (changedTarget) {
      _userScrolled = false;
      _syncCurrentFromWidget();
      if (!_isMushaf && _scrollController.isAttached) {
        final idx = _initialListIndex();
        _scrollController.jumpTo(index: idx);
      }
    }
  }

  void _buildContinuousItems() {
    final surahMap = {for (final s in widget.surahs) s.n: s};
    final items = <_ReaderItem>[];
    final headerIndex = <int, int>{};
    final verseIndex = <int, int>{};

    int? lastSurahNum;
    for (final v in widget.allVerses) {
      final surah = surahMap[v.surah] ?? widget.initialSurah;
      if (lastSurahNum != v.surah) {
        headerIndex[v.surah] = items.length;
        items.add(_SurahHeaderItem(surah));
        if (surah.hasBasmala) {
          items.add(_BasmalaItem(surah));
        }
        lastSurahNum = v.surah;
      }
      verseIndex[v.id] = items.length;
      items.add(_VerseItem(surah, v));
    }

    _items = items;
    _surahHeaderIndex = headerIndex;
    _verseIdToIndex = verseIndex;
  }

  void _syncCurrentFromWidget() {
    _currentSurah = widget.initialSurah;
    _currentAyah = widget.startAyah;
    _currentPage = widget.currentPage;
    _currentVerseId = widget.startVerseId;

    if (_currentVerseId == null && widget.allVerses.isNotEmpty) {
      final match = widget.allVerses.where(
        (v) => v.surah == widget.initialSurah.n && v.ayah == widget.startAyah,
      );
      if (match.isNotEmpty) {
        _currentVerseId = match.first.id;
        _currentPage = widget.riwaya.hasPages ? match.first.page : 1;
      }
    }
  }

  int _initialListIndex() {
    if (_items.isEmpty) return 0;
    if (widget.startVerseId != null) {
      final byId = _verseIdToIndex[widget.startVerseId!];
      if (byId != null) return byId;
    }
    if (widget.startAyah <= 1) {
      return _surahHeaderIndex[widget.initialSurah.n] ?? 0;
    }
    final match = _items.indexWhere(
      (item) =>
          item is _VerseItem &&
          item.surah.n == widget.initialSurah.n &&
          item.verse.ayah == widget.startAyah,
    );
    if (match >= 0) return match;
    return _surahHeaderIndex[widget.initialSurah.n] ?? 0;
  }

  void _onScroll() {
    if (_isMushaf || _items.isEmpty) return;
    final visible = _positions.itemPositions.value
        .where((item) => item.itemTrailingEdge > 0.1)
        .toList();
    if (visible.isEmpty) return;

    final topIndex = visible
        .map((item) => item.index)
        .reduce((a, b) => a < b ? a : b)
        .clamp(0, _items.length - 1);
    final topItem = _items[topIndex];

    final nextSurah = topItem.surah;
    final nextAyah = topItem is _VerseItem ? topItem.verse.ayah : 1;
    final nextVerseId = topItem is _VerseItem ? topItem.verse.id : null;
    final nextPage = widget.riwaya.hasPages
        ? (topItem is _VerseItem ? topItem.verse.page : nextSurah.page)
        : 1;

    final surahChanged = _currentSurah.n != nextSurah.n;
    if (_currentVerseId == nextVerseId && !surahChanged && _userScrolled) {
      return;
    }
    _userScrolled = true;
    _currentAyah = nextAyah;
    _currentPage = nextPage;
    _currentVerseId = nextVerseId;

    if (surahChanged && mounted) {
      setState(() => _currentSurah = nextSurah);
    } else {
      _currentSurah = nextSurah;
    }

    widget.progressStore.schedule(
      widget.riwaya.id,
      ReadingPosition(
        surah: _currentSurah.n,
        ayah: _currentAyah,
        page: _currentPage,
        verseId: _currentVerseId,
      ),
    );
  }

  void _jumpToSurah(int surahNumber) {
    final target = surahNumber.clamp(1, 114);
    final idx = _surahHeaderIndex[target];
    if (idx == null || !_scrollController.isAttached) return;
    final surah = widget.surahs.where((s) => s.n == target).firstOrNull;
    if (surah == null) return;

    final page = widget.riwaya.hasPages ? surah.page : 1;
    widget.progressStore.saveLastNow(
      widget.riwaya.id,
      ReadingPosition(surah: surah.n, ayah: 1, page: page),
    );
    setState(() {
      _currentSurah = surah;
      _currentAyah = 1;
      _currentPage = page;
      _currentVerseId = null;
    });
    _scrollController.jumpTo(index: idx);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      widget.progressStore.flush();
    }
  }

  @override
  void dispose() {
    _positions.itemPositions.removeListener(_onScroll);
    WidgetsBinding.instance.removeObserver(this);
    widget.progressStore.flush();
    super.dispose();
  }

  Future<void> _saveManualBookmark() async {
    final pos = ReadingPosition(
      surah: _currentSurah.n,
      ayah: _currentAyah,
      page: widget.riwaya.hasPages ? _currentPage : 1,
      verseId: _currentVerseId,
    );
    await widget.progressStore.saveBookmark(widget.riwaya.id, pos);
    widget.onBookmarkSaved(pos);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            'تم حفظ علامتك في ${_currentSurah.name} — آية ${toArabicDigits(pos.ayah)}',
            style: const TextStyle(fontSize: 22),
          ),
        ),
      );
    }
  }

  Widget _controlButton({
    required String label,
    required VoidCallback? onTap,
    bool filled = true,
  }) {
    final p = widget.palette;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Semantics(
          button: true,
          enabled: onTap != null,
          label: label.replaceAll('\n', ' '),
          child: filled
              ? FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(72),
                    backgroundColor: p.primary,
                    foregroundColor: p.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                  ),
                  onPressed: onTap,
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                )
              : OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(72),
                    backgroundColor: p.surface,
                    foregroundColor: p.text,
                    side: BorderSide(color: p.primary, width: 2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                  ),
                  onPressed: onTap,
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final title = _isMushaf
        ? 'صفحة ${toArabicDigits(widget.currentPage)}'
        : _currentSurah.name;
    final quranFont = widget.fontAvailable ? widget.riwaya.font : null;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            title,
            style: TextStyle(
              fontFamily: quranFont,
              fontSize: 25,
            ),
          ),
          actions: [
            if (widget.bookmark != null)
              Semantics(
                button: true,
                label: 'اذهب إلى علامتي المحفوظة',
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: p.onPrimary,
                    minimumSize: const Size(72, 56),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: widget.onGoToBookmark,
                  icon: const Icon(Icons.bookmark, size: 24),
                  label: const Text(
                    'اذهب إلى علامتي',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        ),
        body: !widget.fontAvailable
            ? MissingFontNotice(
                riwaya: widget.riwaya,
                palette: p,
                onOpenSettings: widget.onOpenSettings,
              )
            : _isMushaf
                ? _buildMushafView(quranFont, p)
                : _buildLargeTextView(quranFont, p),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Container(
            color: p.surface,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    _controlButton(
                      label: 'تكبير\n+',
                      onTap: () => widget.onFontSizeChanged(
                        (widget.fontSize + 4).clamp(26.0, 70.0),
                      ),
                    ),
                    _controlButton(
                      label: 'تصغير\n−',
                      onTap: () => widget.onFontSizeChanged(
                        (widget.fontSize - 4).clamp(26.0, 70.0),
                      ),
                    ),
                    _controlButton(
                      label: 'احفظ\nموضعي',
                      onTap: _saveManualBookmark,
                    ),
                  ],
                ),
                Row(
                  children: [
                    _controlButton(
                      label: _isMushaf ? 'الصفحة\nالسابقة' : 'السابق',
                      filled: false,
                      onTap: _isMushaf
                          ? widget.onPrevPage
                          : (_currentSurah.n > 1
                              ? () => _jumpToSurah(_currentSurah.n - 1)
                              : null),
                    ),
                    _controlButton(
                      label: 'الفهرس',
                      filled: false,
                      onTap: widget.onOpenIndex,
                    ),
                    _controlButton(
                      label: _isMushaf ? 'الصفحة\nالتالية' : 'التالي',
                      filled: false,
                      onTap: _isMushaf
                          ? widget.onNextPage
                          : (_currentSurah.n < 114
                              ? () => _jumpToSurah(_currentSurah.n + 1)
                              : null),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLargeTextView(String? quranFont, AppPalette p) {
    return ScrollablePositionedList.builder(
      itemScrollController: _scrollController,
      initialScrollIndex: _initialListIndex(),
      itemPositionsListener: _positions,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      itemCount: _items.length,
      itemBuilder: (context, index) {
        final item = _items[index];

        if (item is _SurahHeaderItem) {
          return Padding(
            padding: const EdgeInsets.only(top: 28, bottom: 16),
            child: Semantics(
              header: true,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  item.surah.name,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: quranFont,
                    fontSize: (widget.fontSize * 0.85).clamp(24.0, 48.0),
                    height: 1.6,
                    fontWeight: FontWeight.w700,
                    color: p.primary,
                  ),
                ),
              ),
            ),
          );
        }

        if (item is _BasmalaItem) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 20, top: 2),
            child: Semantics(
              header: true,
              child: Text(
                // البسملة كما في جدول surah بدون أي تعديل
                item.surah.basmala!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: quranFont,
                  fontSize: (widget.fontSize * 0.92).clamp(24.0, 62.0),
                  height: 2.1,
                  color: p.primary,
                ),
              ),
            ),
          );
        }

        final verse = (item as _VerseItem).verse;
        return Padding(
          // بدون أي خطوط فاصلة بين الآيات أو الأسطر
          padding: const EdgeInsets.only(bottom: 20),
          child: Semantics(
            label: 'آية ${verse.ayah}',
            child: Text(
              // النص القرآني يُعرض حرفياً من قاعدة البيانات بدون normalize أو replace
              '${verse.text} ﴿${toArabicDigits(verse.ayah)}﴾',
              textAlign: TextAlign.right,
              softWrap: true,
              style: TextStyle(
                fontFamily: quranFont,
                fontSize: widget.fontSize,
                height: 2.15,
                color: p.text,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMushafView(String? quranFont, AppPalette p) {
    if (widget.pageLines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'لا توجد أسطر لوضع المصحف لهذه الصفحة.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 24, color: p.text),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isLandscape = constraints.maxWidth > constraints.maxHeight;
        final mushafFontSize = isLandscape
            ? (widget.fontSize * 0.85).clamp(20.0, 42.0)
            : (widget.fontSize * 0.62).clamp(16.0, 32.0);

        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth - 24),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final pl in widget.pageLines)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        // أسطر المصحف كما في page_line بدون أي تعديل
                        pl.text,
                        textAlign: TextAlign.justify,
                        textDirection: TextDirection.rtl,
                        style: TextStyle(
                          fontFamily: quranFont,
                          fontSize: mushafFontSize,
                          height: 1.85,
                          color: p.text,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
