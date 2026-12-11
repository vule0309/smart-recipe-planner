import 'package:flutter/material.dart';

/// Folds Vietnamese diacritics and normalizes whitespace for forgiving search.
String foldVietnameseDiacritics(String input) {
  final lower = input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final buffer = StringBuffer();
  for (var i = 0; i < lower.length; i++) {
    final ch = lower[i];
    buffer.write(_vietnameseCharMap[ch] ?? ch);
  }
  return buffer.toString();
}

const Map<String, String> _vietnameseCharMap = {
  'à': 'a',
  'á': 'a',
  'ạ': 'a',
  'ả': 'a',
  'ã': 'a',
  'â': 'a',
  'ầ': 'a',
  'ấ': 'a',
  'ậ': 'a',
  'ẩ': 'a',
  'ẫ': 'a',
  'ă': 'a',
  'ằ': 'a',
  'ắ': 'a',
  'ặ': 'a',
  'ẳ': 'a',
  'ẵ': 'a',
  'đ': 'd',
  'è': 'e',
  'é': 'e',
  'ẹ': 'e',
  'ẻ': 'e',
  'ẽ': 'e',
  'ê': 'e',
  'ề': 'e',
  'ế': 'e',
  'ệ': 'e',
  'ể': 'e',
  'ễ': 'e',
  'ì': 'i',
  'í': 'i',
  'ị': 'i',
  'ỉ': 'i',
  'ĩ': 'i',
  'ò': 'o',
  'ó': 'o',
  'ọ': 'o',
  'ỏ': 'o',
  'õ': 'o',
  'ô': 'o',
  'ồ': 'o',
  'ố': 'o',
  'ộ': 'o',
  'ổ': 'o',
  'ỗ': 'o',
  'ơ': 'o',
  'ờ': 'o',
  'ớ': 'o',
  'ợ': 'o',
  'ở': 'o',
  'ỡ': 'o',
  'ù': 'u',
  'ú': 'u',
  'ụ': 'u',
  'ủ': 'u',
  'ũ': 'u',
  'ư': 'u',
  'ừ': 'u',
  'ứ': 'u',
  'ự': 'u',
  'ử': 'u',
  'ữ': 'u',
  'ỳ': 'y',
  'ý': 'y',
  'ỵ': 'y',
  'ỷ': 'y',
  'ỹ': 'y',
};

/// Single selectable option displayed inside [SearchablePickerField].
class PickerOption<T> {
  const PickerOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.searchKeywords,
  });

  final T value;
  final String label;
  final String? subtitle;
  final String? searchKeywords;
}

class _PickerSelection<T> {
  const _PickerSelection(this.value);

  final T value;
}

/// Compact Material 3 selector field that opens a bounded, searchable bottom
/// sheet instead of an unbounded dropdown overlay.
class SearchablePickerField<T> extends StatelessWidget {
  const SearchablePickerField({
    required this.labelText,
    required this.sheetTitle,
    required this.options,
    required this.selectedValue,
    required this.onChanged,
    this.searchHintText = 'Tìm nhanh nguyên liệu...',
    this.emptySearchText = 'Không tìm thấy nguyên liệu phù hợp.',
    this.enabled = true,
    this.valueMatcher,
    super.key,
  });

  final String labelText;
  final String sheetTitle;
  final List<PickerOption<T>> options;
  final T selectedValue;
  final ValueChanged<T>? onChanged;
  final String searchHintText;
  final String emptySearchText;
  final bool enabled;
  final bool Function(T a, T b)? valueMatcher;

  bool _matches(T a, T b) {
    return valueMatcher != null ? valueMatcher!(a, b) : a == b;
  }

  PickerOption<T>? _findSelected() {
    for (final option in options) {
      if (_matches(option.value, selectedValue)) {
        return option;
      }
    }
    return null;
  }

  Future<void> _openSheet(BuildContext context) async {
    final result = await showModalBottomSheet<_PickerSelection<T>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _SearchablePickerSheet<T>(
        title: sheetTitle,
        searchHintText: searchHintText,
        emptySearchText: emptySearchText,
        options: options,
        selectedValue: selectedValue,
        matches: _matches,
      ),
    );
    if (result != null && onChanged != null) {
      onChanged!(result.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _findSelected();
    final isInteractive = enabled && onChanged != null;
    final theme = Theme.of(context);

    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: isInteractive ? () => _openSheet(context) : null,
      child: InputDecorator(
        isEmpty: selected == null,
        decoration: InputDecoration(
          labelText: labelText,
          enabled: isInteractive,
          border: const OutlineInputBorder(),
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: Text(
          selected?.label ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: isInteractive
              ? theme.textTheme.bodyLarge
              : theme.textTheme.bodyLarge?.copyWith(color: theme.disabledColor),
        ),
      ),
    );
  }
}

class _SearchablePickerSheet<T> extends StatefulWidget {
  const _SearchablePickerSheet({
    required this.title,
    required this.searchHintText,
    required this.emptySearchText,
    required this.options,
    required this.selectedValue,
    required this.matches,
  });

  final String title;
  final String searchHintText;
  final String emptySearchText;
  final List<PickerOption<T>> options;
  final T selectedValue;
  final bool Function(T a, T b) matches;

  @override
  State<_SearchablePickerSheet<T>> createState() =>
      _SearchablePickerSheetState<T>();
}

class _SearchablePickerSheetState<T> extends State<_SearchablePickerSheet<T>> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<PickerOption<T>> get _filteredOptions {
    final normalizedQuery = foldVietnameseDiacritics(_query);
    if (normalizedQuery.isEmpty) {
      return widget.options;
    }
    return widget.options
        .where((option) {
          final target = foldVietnameseDiacritics(
            '${option.label} ${option.subtitle ?? ''} ${option.searchKeywords ?? ''}',
          );
          return target.contains(normalizedQuery);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final maxHeight = (media.size.height * 0.65).clamp(300.0, 560.0);
    final filtered = _filteredOptions;

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SizedBox(
        height: maxHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Đóng',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: widget.searchHintText,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          tooltip: 'Xóa tìm kiếm',
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.clear),
                        )
                      : null,
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search_off,
                              size: 40,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              widget.emptySearchText,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            if (_query.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              TextButton(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _query = '');
                                },
                                child: const Text('Xóa từ khóa'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final option = filtered[index];
                        final isSelected = widget.matches(
                          option.value,
                          widget.selectedValue,
                        );
                        return ListTile(
                          dense: true,
                          selected: isSelected,
                          title: Text(
                            option.label,
                            style: isSelected
                                ? theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.primary,
                                  )
                                : theme.textTheme.bodyLarge,
                          ),
                          subtitle: option.subtitle != null
                              ? Text(option.subtitle!)
                              : null,
                          trailing: isSelected
                              ? Icon(
                                  Icons.check,
                                  color: theme.colorScheme.primary,
                                )
                              : null,
                          onTap: () {
                            Navigator.of(context)
                                .pop(_PickerSelection<T>(option.value));
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
