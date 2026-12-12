/// Structured preview extracted progressively from an incomplete JSON stream.
class AiStreamingDishPreview {
  const AiStreamingDishPreview({
    this.name,
    this.summary,
    this.servings,
    this.estimatedMinutes,
    this.dietaryTags = const <String>[],
    this.ingredients = const <AiStreamingIngredientPreview>[],
    this.steps = const <String>[],
  });

  final String? name;
  final String? summary;
  final int? servings;
  final int? estimatedMinutes;
  final List<String> dietaryTags;
  final List<AiStreamingIngredientPreview> ingredients;
  final List<String> steps;

  bool get hasContent =>
      (name != null && name!.trim().isNotEmpty) ||
      (summary != null && summary!.trim().isNotEmpty) ||
      servings != null ||
      estimatedMinutes != null ||
      dietaryTags.isNotEmpty ||
      ingredients.isNotEmpty ||
      steps.isNotEmpty;
}

/// Partial or completed ingredient entry extracted during AI JSON streaming.
class AiStreamingIngredientPreview {
  const AiStreamingIngredientPreview({
    required this.name,
    this.quantityText,
    this.unit,
  });

  final String name;
  final String? quantityText;
  final String? unit;

  String get formattedLine {
    final qty = quantityText?.trim();
    final unitText = unit?.trim();
    if (qty != null &&
        qty.isNotEmpty &&
        unitText != null &&
        unitText.isNotEmpty) {
      return '$name: $qty $unitText';
    }
    if (qty != null && qty.isNotEmpty) {
      return '$name: $qty';
    }
    if (unitText != null && unitText.isNotEmpty) {
      return '$name ($unitText)';
    }
    return name;
  }
}

/// Incrementally extracts human-readable dish fields from a partial JSON stream
/// so users never see raw JSON syntax while waiting for AI generation.
class AiStreamingPreviewParser {
  const AiStreamingPreviewParser();

  AiStreamingDishPreview parse(String rawText) {
    final trimmed = _stripCodeFencePrefix(rawText.trimLeft());
    if (trimmed.isEmpty) {
      return const AiStreamingDishPreview();
    }

    if (!trimmed.startsWith('{')) {
      if (trimmed.startsWith('[') || trimmed.startsWith('"')) {
        return const AiStreamingDishPreview();
      }
      return AiStreamingDishPreview(summary: trimmed);
    }

    final scanner = _PartialJsonScanner(trimmed);
    return scanner.parseRootObject();
  }

  String _stripCodeFencePrefix(String input) {
    if (!input.startsWith('```')) return input;
    final firstNewline = input.indexOf('\n');
    if (firstNewline == -1) return '';
    return input.substring(firstNewline + 1).trimLeft();
  }
}

class _PartialJsonScanner {
  _PartialJsonScanner(this.source);

  final String source;
  int index = 0;

  bool get isAtEnd => index >= source.length;

  void skipWhitespace() {
    while (!isAtEnd) {
      final ch = source.codeUnitAt(index);
      if (ch == 0x20 || ch == 0x0A || ch == 0x0D || ch == 0x09) {
        index++;
      } else {
        break;
      }
    }
  }

  AiStreamingDishPreview parseRootObject() {
    skipWhitespace();
    if (isAtEnd || source[index] != '{') {
      return const AiStreamingDishPreview();
    }
    index++;

    String? name;
    String? summary;
    int? servings;
    int? estimatedMinutes;
    var dietaryTags = <String>[];
    var ingredients = <AiStreamingIngredientPreview>[];
    var steps = <String>[];

    while (!isAtEnd) {
      skipWhitespace();
      if (isAtEnd || source[index] == '}') break;
      if (source[index] == ',') {
        index++;
        continue;
      }
      if (source[index] != '"') {
        index++;
        continue;
      }

      final keyResult = _readString();
      if (!keyResult.closed) break;

      skipWhitespace();
      if (isAtEnd || source[index] != ':') break;
      index++;
      skipWhitespace();
      if (isAtEnd) break;

      switch (keyResult.value) {
        case 'name':
          if (source[index] == '"') {
            final res = _readString();
            if (res.value.trim().isNotEmpty) {
              name = res.value;
            }
          } else {
            _skipValue();
          }
        case 'summary':
          if (source[index] == '"') {
            final res = _readString();
            if (res.value.trim().isNotEmpty) {
              summary = res.value;
            }
          } else {
            _skipValue();
          }
        case 'servings':
          servings = _readIntIfComplete() ?? servings;
        case 'estimatedMinutes':
          estimatedMinutes = _readIntIfComplete() ?? estimatedMinutes;
        case 'dietaryTags':
          if (source[index] == '[') {
            dietaryTags = _readStringArray(includeIncompleteLast: false);
          } else {
            _skipValue();
          }
        case 'ingredients':
          if (source[index] == '[') {
            ingredients = _readIngredientsArray();
          } else {
            _skipValue();
          }
        case 'steps':
          if (source[index] == '[') {
            steps = _readStringArray(includeIncompleteLast: true);
          } else {
            _skipValue();
          }
        default:
          _skipValue();
      }
    }

    return AiStreamingDishPreview(
      name: name,
      summary: summary,
      servings: servings,
      estimatedMinutes: estimatedMinutes,
      dietaryTags: dietaryTags,
      ingredients: ingredients,
      steps: steps,
    );
  }

  List<String> _readStringArray({required bool includeIncompleteLast}) {
    final result = <String>[];
    if (isAtEnd || source[index] != '[') return result;
    index++;

    while (!isAtEnd) {
      skipWhitespace();
      if (isAtEnd) break;
      final ch = source[index];
      if (ch == ']') {
        index++;
        break;
      }
      if (ch == ',') {
        index++;
        continue;
      }
      if (ch == '"') {
        final str = _readString();
        if (str.closed || includeIncompleteLast) {
          if (str.value.trim().isNotEmpty) {
            result.add(str.value);
          }
        }
        if (!str.closed) break;
      } else {
        _skipValue();
      }
    }
    return result;
  }

  List<AiStreamingIngredientPreview> _readIngredientsArray() {
    final result = <AiStreamingIngredientPreview>[];
    if (isAtEnd || source[index] != '[') return result;
    index++;

    while (!isAtEnd) {
      skipWhitespace();
      if (isAtEnd) break;
      final ch = source[index];
      if (ch == ']') {
        index++;
        break;
      }
      if (ch == ',') {
        index++;
        continue;
      }
      if (ch == '{') {
        final item = _readIngredientObject();
        if (item != null) {
          result.add(item);
        }
      } else {
        _skipValue();
      }
    }
    return result;
  }

  AiStreamingIngredientPreview? _readIngredientObject() {
    if (isAtEnd || source[index] != '{') return null;
    index++;

    String? ingName;
    String? quantityText;
    String? unit;

    while (!isAtEnd) {
      skipWhitespace();
      if (isAtEnd) break;
      final ch = source[index];
      if (ch == '}') {
        index++;
        break;
      }
      if (ch == ',') {
        index++;
        continue;
      }
      if (ch != '"') {
        index++;
        continue;
      }

      final keyRes = _readString();
      if (!keyRes.closed) break;

      skipWhitespace();
      if (isAtEnd || source[index] != ':') break;
      index++;
      skipWhitespace();
      if (isAtEnd) break;

      switch (keyRes.value) {
        case 'name':
          if (source[index] == '"') {
            final res = _readString();
            if (res.value.trim().isNotEmpty) {
              ingName = res.value;
            }
          } else {
            _skipValue();
          }
        case 'quantity':
          quantityText = _readScalarAsTextIfComplete() ?? quantityText;
        case 'unit':
          if (source[index] == '"') {
            final res = _readString();
            if (res.closed && res.value.trim().isNotEmpty) {
              unit = res.value;
            }
          } else {
            _skipValue();
          }
        default:
          _skipValue();
      }
    }

    if (ingName == null || ingName.trim().isEmpty) return null;
    return AiStreamingIngredientPreview(
      name: ingName.trim(),
      quantityText: quantityText,
      unit: unit,
    );
  }

  int? _readIntIfComplete() {
    final raw = _readPrimitiveTokenIfComplete();
    if (raw == null) return null;
    return int.tryParse(raw) ?? double.tryParse(raw)?.round();
  }

  String? _readScalarAsTextIfComplete() {
    if (isAtEnd) return null;
    if (source[index] == '"') {
      final res = _readString();
      return res.closed && res.value.trim().isNotEmpty
          ? res.value.trim()
          : null;
    }
    final token = _readPrimitiveTokenIfComplete();
    if (token == null || token == 'null') return null;
    return token;
  }

  String? _readPrimitiveTokenIfComplete() {
    final start = index;
    while (!isAtEnd) {
      final ch = source[index];
      if (ch == ',' || ch == '}' || ch == ']' || _isWhitespaceChar(ch)) {
        final raw = source.substring(start, index).trim();
        return raw.isEmpty ? null : raw;
      }
      index++;
    }
    // Reached end of current buffer without a delimiter, token might be cut mid-number.
    return null;
  }

  ({String value, bool closed}) _readString() {
    if (isAtEnd || source[index] != '"') {
      return (value: '', closed: false);
    }
    index++; // skip opening quote
    final buffer = StringBuffer();

    while (!isAtEnd) {
      final ch = source[index];
      if (ch == '"') {
        index++;
        return (value: buffer.toString(), closed: true);
      }
      if (ch == r'\') {
        index++;
        if (isAtEnd) {
          return (value: buffer.toString(), closed: false);
        }
        final esc = source[index];
        index++;
        switch (esc) {
          case '"':
            buffer.write('"');
          case r'\':
            buffer.write(r'\');
          case '/':
            buffer.write('/');
          case 'b':
            buffer.write('\b');
          case 'f':
            buffer.write('\f');
          case 'n':
            buffer.write('\n');
          case 'r':
            buffer.write('\r');
          case 't':
            buffer.write('\t');
          case 'u':
            if (index + 4 <= source.length) {
              final hex = source.substring(index, index + 4);
              final codeUnit = int.tryParse(hex, radix: 16);
              if (codeUnit != null) {
                buffer.writeCharCode(codeUnit);
                index += 4;
              }
            } else {
              // Incomplete \u escape at stream boundary.
              index = source.length;
              return (value: buffer.toString(), closed: false);
            }
          default:
            buffer.write(esc);
        }
        continue;
      }
      buffer.write(ch);
      index++;
    }

    return (value: buffer.toString(), closed: false);
  }

  void _skipValue() {
    skipWhitespace();
    if (isAtEnd) return;
    final ch = source[index];
    if (ch == '"') {
      _readString();
      return;
    }
    if (ch != '{' && ch != '[') {
      while (!isAtEnd) {
        final c = source[index];
        if (c == ',' || c == '}' || c == ']') break;
        index++;
      }
      return;
    }

    var depth = 0;
    while (!isAtEnd) {
      final c = source[index];
      if (c == '"') {
        _readString();
        continue;
      }
      if (c == '{' || c == '[') {
        depth++;
      } else if (c == '}' || c == ']') {
        depth--;
        index++;
        if (depth <= 0) break;
        continue;
      }
      index++;
    }
  }

  bool _isWhitespaceChar(String ch) =>
      ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t';
}
