// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

void main() => runApp(const MyApp());

// ───────────────────────────── GLOBAL RASTER CACHE ─────────────────────────────
final Map<String, ui.Image> _globalRasterCache = {};

class RasterCacheManager {
  static Future<ui.Image?> get(String key, Future<ui.Image> Function() loader) async {
    final cached = _globalRasterCache[key];
    if (cached != null) return cached;

    try {
      final img = await loader();
      _globalRasterCache[key] = img;
      return img;
    } catch (e) {
      print('Raster cache load failed for $key: $e');
      return null;
    }
  }

  static void clear() {
    for (final img in _globalRasterCache.values) {
      img.dispose();
    }
    _globalRasterCache.clear();
  }
}

// ─────────────────────────────────── APP UI ───────────────────────────────────
class MyApp extends StatelessWidget {
  const MyApp({super.key});

  static const String kBnFont = 'NotoSansBengali'; // ✅ set this in pubspec.yaml

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Math Render + Security Demo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        // ✅ Fix Bangla: use a Bengali-capable font globally
        fontFamily: kBnFont,
      ),
      home: const DemoHome(),
    );
  }
}

class DemoHome extends StatefulWidget {
  const DemoHome({super.key});

  @override
  State<DemoHome> createState() => _DemoHomeState();
}

class _DemoHomeState extends State<DemoHome> {
  String _status = 'Ready';
  List<Question> _questions = const [];

  @override
  void initState() {
    super.initState();
    _runFullPipeline();
  }

  Future<void> _runFullPipeline() async {
    setState(() => _status = 'Cleaning Quill HTML → blocks…');

    final quillHtml = sampleType2QuillHtml;

    // 1) CLEANER: parse Quill HTML -> blocks
    final blocks = QuillCleaner.extractBlocks(quillHtml);

    // Build 60 questions (same content → perfect for scroll perf test)
    final rawQuestions = List.generate(
      60,
          (i) => {
        "id": "Q_${i + 1}",
        "blocks": blocks.map((b) => b.toJson()).toList(growable: false),
      },
    );

    setState(() => _status = 'Encrypting payload (simulated server)…');

    // 2) SECURITY: encrypt the JSON payload (simulate backend)
    final payloadJson = jsonEncode(rawQuestions);

    // Demo key (DO NOT hardcode in production)
    final key = SecretKey(List<int>.generate(32, (i) => (i * 7 + 13) & 0xFF));

    final secured = await CryptoBox.encryptString(payloadJson, key);

    setState(() => _status = 'Decrypting payload (simulated client)…');

    // 2) SECURITY: decrypt payload (client side)
    final decryptedJson = await CryptoBox.decryptToString(secured, key);
    final decoded = (jsonDecode(decryptedJson) as List).cast<Map<String, dynamic>>();
    final questions = decoded.map(Question.fromJson).toList(growable: false);

    setState(() {
      _questions = questions;
      _status = 'Done ✅ Loaded ${_questions.length} questions';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Flutter Math Render + Security (Single File)'),
        actions: [
          IconButton(
            tooltip: 'Re-run pipeline',
            onPressed: _runFullPipeline,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Clear raster cache',
            onPressed: () {
              RasterCacheManager.clear();
              setState(() => _status = 'Raster cache cleared ✅');
            },
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: _questions.isEmpty
          ? Center(child: Text(_status, textAlign: TextAlign.center))
          : Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            color: Colors.black12.withOpacity(0.05),
            child: Text(_status),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              cacheExtent: 1400,
              addAutomaticKeepAlives: false,
              physics: const ClampingScrollPhysics(),
              itemCount: _questions.length,
              itemBuilder: (context, i) {
                final q = _questions[i];
                return QuestionCard(question: q);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class QuestionCard extends StatelessWidget {
  final Question question;

  const QuestionCard({super.key, required this.question});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(question.id, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              BlockRenderer(blocks: question.blocks),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────── MODELS ───────────────────────────────────
sealed class Block {
  const Block();
  Map<String, dynamic> toJson();
}

class TextBlock extends Block {
  final String text;
  const TextBlock(this.text);

  @override
  Map<String, dynamic> toJson() => {"t": "text", "v": text};

  static TextBlock fromJson(Map<String, dynamic> j) => TextBlock(j["v"] as String);
}

class LatexBlock extends Block {
  final String tex;
  final String kind; // "aligned" | "tex"
  final String cacheKey; // ✅ stable key used for raster cache

  const LatexBlock(
      this.tex, {
        this.kind = "tex",
        required this.cacheKey,
      });

  @override
  Map<String, dynamic> toJson() => {"t": "latex_block", "v": tex, "kind": kind, "k": cacheKey};

  static LatexBlock fromJson(Map<String, dynamic> j) => LatexBlock(
    j["v"] as String,
    kind: (j["kind"] ?? "tex") as String,
    cacheKey: (j["k"] ?? (j["v"] as String).hashCode.toString()) as String,
  );
}

class Question {
  final String id;
  final List<Block> blocks;

  const Question({required this.id, required this.blocks});

  factory Question.fromJson(Map<String, dynamic> j) {
    final blocksJson = (j["blocks"] as List).cast<Map<String, dynamic>>();
    final blocks = <Block>[];

    for (final b in blocksJson) {
      final t = b["t"];
      if (t == "text") blocks.add(TextBlock.fromJson(b));
      if (t == "latex_block") blocks.add(LatexBlock.fromJson(b));
    }

    return Question(id: j["id"] as String, blocks: blocks);
  }
}

// ───────────────────────────────── RENDERER ───────────────────────────────────
class BlockRenderer extends StatelessWidget {
  final List<Block> blocks;
  const BlockRenderer({super.key, required this.blocks});

  bool _isNewline(Block b) => b is TextBlock && b.text == "\n";

  @override
  Widget build(BuildContext context) {
    final maxWidth = MediaQuery.sizeOf(context).width - 48;

    final spans = <InlineSpan>[];

    for (final b in blocks) {
      if (_isNewline(b)) {
        // real line break
        spans.add(const TextSpan(text: "\n"));
        continue;
      }

      if (b is TextBlock) {
        final t = b.text;
        if (t.isEmpty) continue;

        // Bold "ধাপ X:" if you want (optional)
        final isStep = RegExp(r'^\s*ধাপ\s*\d+\s*:\s*$').hasMatch(t.trim());

        spans.add(
          TextSpan(
            text: t,
            style: TextStyle(
              fontSize: 16,
              height: 1.45,
              fontWeight: isStep ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        );
        continue;
      }

      if (b is LatexBlock) {
        // INLINE math (no Wrap)
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Transform.translate(
              offset: const Offset(0, 1.5), // ✅ adjust baseline down a bit
              child: Math.tex(
                b.tex,
                mathStyle: MathStyle.text,
                textStyle: GoogleFonts.notoSansBengali(
                  fontSize: 16,
                  height: 1.0,
                ),
              ),
            ),
          ),
        );
      }
    }

    return RichText(
      textAlign: TextAlign.start,
      text: TextSpan(
        style: GoogleFonts.notoSansBengali(
          fontSize: 16,
          height: 1.45,
          color: Colors.black,
        ),
        children: spans,
      ),
      softWrap: true,
    );
  }
}


// ───────────────────────────── OPTIMIZED RASTER MATH ───────────────────────────
class RasterMath extends StatefulWidget {
  final Widget child;
  final double pixelRatio;
  final double? maxWidth;
  final String cacheKey;

  const RasterMath({
    super.key,
    required this.child,
    this.pixelRatio = 1.55,
    this.maxWidth,
    required this.cacheKey,
  });

  @override
  State<RasterMath> createState() => _RasterMathState();
}

class _RasterMathState extends State<RasterMath> {
  final GlobalKey _boundaryKey = GlobalKey();

  ui.Image? _image;
  bool _capturing = false;
  String? _loadedKey; // track which cacheKey we loaded

  @override
  void didUpdateWidget(covariant RasterMath oldWidget) {
    super.didUpdateWidget(oldWidget);

    // If key changes, just drop reference.
    // ❌ DO NOT dispose (cache owns the image).
    if (widget.cacheKey != oldWidget.cacheKey || widget.pixelRatio != oldWidget.pixelRatio) {
      _image = null;
      _loadedKey = null;
      _startCapture();
    }
  }

  @override
  void dispose() {
    // ❌ DO NOT dispose _image here (global cache owns it)
    _image = null;
    _loadedKey = null;
    super.dispose();
  }

  void _startCapture() {
    if (!mounted || _capturing) return;
    _capturing = true;

    final key = "${widget.cacheKey}_${widget.pixelRatio}";

    RasterCacheManager.get(key, _captureImage).then((img) {
      if (!mounted) return;
      if (img != null) {
        setState(() {
          _image = img;
          _loadedKey = key;
        });
      }
      _capturing = false;
    }).catchError((_) {
      _capturing = false;
    });
  }

  Future<ui.Image> _captureImage() async {
    await WidgetsBinding.instance.endOfFrame;

    final ctx = _boundaryKey.currentContext;
    final render = ctx?.findRenderObject();
    final boundary = render is RenderRepaintBoundary ? render : null;

    if (boundary == null) throw Exception('Boundary not found');

    return boundary.toImage(pixelRatio: widget.pixelRatio);
  }

  @override
  Widget build(BuildContext context) {
    if (_image != null) {
      return RawImage(image: _image, filterQuality: FilterQuality.medium);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => _startCapture());

    final child = widget.maxWidth == null
        ? widget.child
        : ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxWidth!),
      child: widget.child,
    );

    return RepaintBoundary(
      key: _boundaryKey,
      child: child,
    );
  }
}

// ───────────────────────────── QUILL HTML → BLOCKS ─────────────────────────────
// ✅ DROP-IN FULL PART (QuillCleaner + helpers) with "।" newline issue fixed

class QuillCleaner {
  static List<Block> extractBlocks(String quillHtml) {
    final doc = html.parse(quillHtml);

    doc.querySelectorAll('.katex, .katex-mathml, .katex-html, math').forEach((e) => e.remove());

    final blocks = <Block>[];

    void pushText(String s) {
      final t = _cleanBanglaText(_decodeHtmlText(s));
      if (t.isEmpty) return;
      blocks.add(TextBlock(t));
    }

    void pushNewLine([int count = 1]) {
      for (int i = 0; i < count; i++) {
        blocks.add(const TextBlock("\n"));
      }
    }

    void pushTex(String tex) {
      final cleaned = _cleanTex(tex);
      if (cleaned.isEmpty) return;
      blocks.add(LatexBlock(cleaned, kind: "tex", cacheKey: _stableKeySync(cleaned)));
    }

    void walk(dom.Node node) {
      if (node.nodeType == dom.Node.TEXT_NODE) {
        pushText(node.text ?? "");
        return;
      }

      if (node is dom.Element) {
        final tag = node.localName;

        if (tag == 'br') {
          pushNewLine();
          return;
        }

        if (tag == 'span' && node.classes.contains('ql-formula')) {
          final raw = node.attributes['data-value'] ?? "";
          final tex = _cleanTex(_decodeHtmlText(raw));

          if (tex.contains(r'\begin{aligned}')) {
            blocks.addAll(_splitAlignedToBanglaAndMath(tex));
          } else {
            pushTex(tex);
          }
          return;
        }

        if (node.classes.contains('katex') || tag == 'math') return;

        for (final child in node.nodes) {
          walk(child);
        }

        if (tag == 'p' || tag == 'div') {
          pushNewLine();
        }
      }
    }

    final body = doc.body ?? doc;
    for (final child in body.nodes) {
      walk(child);
    }

    return _mergeAndNormalize(blocks);
  }

  // ───────────────────────────── main splitter ─────────────────────────────

  static List<Block> _splitAlignedToBanglaAndMath(String tex) {
    var inner = tex.trim();
    inner = inner.replaceFirst(RegExp(r'^\s*\\begin\{aligned\}'), '');
    inner = inner.replaceFirst(RegExp(r'\\end\{aligned\}\s*$'), '');
    inner = inner.trim();

    final rows = inner.split(r'\\').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

    final out = <Block>[];

    for (var row in rows) {
      // handle [10pt]
      final gapMatch = RegExp(r'^\s*\[(\d+(?:\.\d+)?)pt\]\s*').firstMatch(row);
      if (gapMatch != null) {
        out.add(const TextBlock("\n"));
        row = row.substring(gapMatch.group(0)!.length).trim();
      }

      row = row.replaceAll('&amp;', '&').trim();
      row = row.replaceFirst(RegExp(r'^\s*&\s*'), '');

      final ampIndex = row.indexOf('&');
      if (ampIndex >= 0) row = row.substring(ampIndex + 1).trim();

      row = row
          .replaceAll(r'\quad', ' ')
          .replaceAll(r'\qquad', ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      final segments = _splitRowToSegments(row);

      for (final seg in segments) {
        if (seg.isText) {
          final t = _cleanBanglaText(seg.value);
          if (t.isNotEmpty) out.add(TextBlock(t));
        } else {
          final m = _cleanTex(seg.value);
          if (m.isNotEmpty) out.add(LatexBlock(m, kind: "tex", cacheKey: _stableKeySync(m)));
        }
      }

      // ✅ Always end row with newline for structure
      out.add(const TextBlock("\n"));
    }

    // trim trailing empty lines
    while (out.isNotEmpty && out.last is TextBlock && (out.last as TextBlock).text.trim().isEmpty) {
      out.removeLast();
    }

    return out;
  }

  static String _fixAbsoluteValueLineBreaks(String s) {
    // Only touch segments that look like absolute value: | ... |
    final chars = s.split('');
    int i = 0;

    while (i < chars.length) {
      if (chars[i] != '|') {
        i++;
        continue;
      }

      // find the closing |
      int j = i + 1;
      while (j < chars.length && chars[j] != '|') {
        j++;
      }
      if (j >= chars.length) break; // no closing bar -> stop

      // Now we have a pair from i..j. Remove \n just inside the bars.
      // Example: "| \n k \n |" => "| k |"
      // But do NOT remove newlines outside the pair.
      if (i + 1 < j && chars[i + 1] == '\n') chars[i + 1] = ' ';
      if (j - 1 > i && chars[j - 1] == '\n') chars[j - 1] = ' ';

      // Also collapse any "\n" inside the pair into spaces (safe for |k| lines)
      for (int k = i + 1; k < j; k++) {
        if (chars[k] == '\n') chars[k] = ' ';
      }

      i = j + 1;
    }

    return chars.join('').replaceAll(RegExp(r'[ ]{2,}'), ' ');
  }

  // ───────────────────────────── segmentation ─────────────────────────────

  static List<_Segment> _splitRowToSegments(String row) {
    final out = <_Segment>[];

    int i = 0;
    while (i < row.length) {
      final idx = row.indexOf(r'\text{', i);

      if (idx == -1) {
        final rest = row.substring(i).trim();
        if (rest.isNotEmpty) out.add(_Segment.latex(rest));
        break;
      }

      final before = row.substring(i, idx).trim();
      if (before.isNotEmpty) out.add(_Segment.latex(before));

      final start = idx + r'\text{'.length;
      int depth = 1;
      int j = start;

      while (j < row.length && depth > 0) {
        final ch = row[j];
        if (ch == '{') depth++;
        if (ch == '}') depth--;
        j++;
      }

      final textInside = (j - 1 >= start) ? row.substring(start, j - 1) : '';
      if (textInside.trim().isNotEmpty) {
        // ✅ split out |k|, (4,8) etc from Bangla text so '|' never becomes its own line
        out.addAll(_splitMathOutOfText(textInside));
      }

      i = j;
    }

    // Post-process latex segments: detach ending punctuation but never make it a "new line"
    final normalized = <_Segment>[];

    for (final seg in out) {
      if (seg.isText) {
        normalized.add(seg);
        continue;
      }

      final latex = seg.value;

      // Extract ending punctuation if any
      final m = RegExp(r'^(.*?)([।,;:]?)\s*$').firstMatch(latex);
      if (m != null) {
        final core = (m.group(1) ?? '').trim();
        final punc = (m.group(2) ?? '');

        if (core.isNotEmpty) normalized.add(_Segment.latex(core));

        if (punc.isNotEmpty) {
          // ✅ attach punctuation to previous TEXT if possible
          if (normalized.isNotEmpty && normalized.last.isText) {
            final last = normalized.removeLast();
            normalized.add(_Segment.text(last.value + punc));
          } else {
            normalized.add(_Segment.text(punc));
          }
        }
      } else {
        normalized.add(seg);
      }
    }

    // ✅ NEW: if punctuation became its own Text segment, attach it to previous Text segment
    return _attachPunctuationToPreviousText(normalized);
  }

  static List<_Segment> _attachPunctuationToPreviousText(List<_Segment> segments) {
    final out = <_Segment>[];

    bool isOnlyPunc(String s) {
      final t = s.trim();
      return t.isNotEmpty && RegExp(r'^[।,;:]+$').hasMatch(t);
    }

    for (final seg in segments) {
      if (seg.isText && isOnlyPunc(seg.value)) {
        if (out.isNotEmpty && out.last.isText) {
          final last = out.removeLast();
          out.add(_Segment.text(last.value + seg.value.trim()));
        } else {
          out.add(seg);
        }
        continue;
      }
      out.add(seg);
    }

    return out;
  }

  // ───────────────────────────── merge/normalize ─────────────────────────────

  static List<Block> _mergeAndNormalize(List<Block> blocks) {
    // 1) Merge adjacent TextBlocks
    final merged = <Block>[];
    for (final b in blocks) {
      if (b is TextBlock) {
        final v = b.text;
        if (v.isEmpty) continue;

        if (merged.isNotEmpty && merged.last is TextBlock) {
          final last = merged.removeLast() as TextBlock;
          merged.add(TextBlock(last.text + v));
        } else {
          merged.add(b);
        }
      } else {
        merged.add(b);
      }
    }

    // 2) Normalize + FIX punctuation-only lines by attaching to previous text
    final out = <Block>[];

    bool isOnlyPunc(String s) {
      final t = s.trim();
      return t.isNotEmpty && RegExp(r'^[।,;:]+$').hasMatch(t);
    }

    for (final b in merged) {
      if (b is TextBlock) {
        var t = _fixAbsoluteValueLineBreaks(b.text)
            .replaceAll('\u00A0', ' ')
            .replaceAll(RegExp(r'[ \t]+\n'), '\n')
            .replaceAll(RegExp(r'\n{3,}'), '\n\n')
            .replaceAll(RegExp(r'\n+([।,;:])'), r'\1')
            .replaceAll(RegExp(r'\s+([।,;:])'), r'\1')
            .trimRight();


        if (t.trim().isEmpty) continue;

        // ✅ If this TextBlock is only punctuation, attach to previous TextBlock
        if (isOnlyPunc(t)) {
          if (out.isNotEmpty && out.last is TextBlock) {
            final prev = out.removeLast() as TextBlock;
            out.add(TextBlock(prev.text + t.trim()));
          } else {
            out.add(TextBlock(t.trim()));
          }
          continue;
        }

        out.add(TextBlock(t));
      } else {
        out.add(b);
      }
    }

    return out;
  }
  static List<_Segment> _splitMathOutOfText(String text) {
    final segs = <_Segment>[];

    // Matches common math tokens appearing in your plain text output
    // 1) |k|, |4| = 4
    // 2) (4, 8), (4, -8)
    // 3) k = \pm 8, |k| = 2 \times 4 etc if typed in text
    final pattern = RegExp(
      r'(\|[^|]+\|(?:\s*=\s*[^()\n]+)?)' // |k| or |4| = 4
      r'|(\([^\)\n]*\))'                 // (4, 8) / (4, -8) / (4, k)
      r'|(\\pm|\\times|\\Rightarrow|\\therefore)', // latex commands if present
    );

    int last = 0;
    for (final m in pattern.allMatches(text)) {
      final start = m.start;
      final end = m.end;

      if (start > last) {
        final before = text.substring(last, start);
        if (before.trim().isNotEmpty) segs.add(_Segment.text(before));
      }

      final token = text.substring(start, end);
      segs.add(_Segment.latex(token.trim()));

      last = end;
    }

    if (last < text.length) {
      final rest = text.substring(last);
      if (rest.trim().isNotEmpty) segs.add(_Segment.text(rest));
    }

    return segs;
  }

}

class _Segment {
  final bool isText;
  final String value;
  const _Segment._(this.isText, this.value);
  factory _Segment.text(String v) => _Segment._(true, v);
  factory _Segment.latex(String v) => _Segment._(false, v);
}

String _cleanBanglaText(String s) {
  return s
      .replaceAll('\uFEFF', '')
      .replaceAll('\u200B', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String _cleanTex(String tex) {
  return tex
      .replaceAll('\uFEFF', '')
      .replaceAll('\u200B', '')
      .replaceAll('&amp;', '&')
      .trim();
}





String _decodeHtmlText(String s) {
  final frag = html.parseFragment(s);
  return (frag.text ?? '').replaceAll('\uFEFF', '').replaceAll('\u200B', '');
}

// A tiny stable key without async: sha256 via cryptography is async,
// so here we do a cheap deterministic key + length.
// If you want true sha256 keys, compute async during parsing/decoding step.
String _stableKeySync(String s) {
  final len = s.length;
  final a = len > 6 ? s.substring(0, 3) : s;
  final b = len > 6 ? s.substring(len - 3) : s;

  return '${len}_${a}_${b}_${s.hashCode}';
}



// ───────────────────────────── SECURITY (AES-GCM) ─────────────────────────────
class SecuredPayload {
  final int v;
  final String nonceB64;
  final String ciphertextB64;
  final String tagB64;

  const SecuredPayload({
    required this.v,
    required this.nonceB64,
    required this.ciphertextB64,
    required this.tagB64,
  });

  Map<String, dynamic> toJson() => {
    "v": v,
    "nonce": nonceB64,
    "ciphertext": ciphertextB64,
    "tag": tagB64,
  };

  factory SecuredPayload.fromJson(Map<String, dynamic> j) => SecuredPayload(
    v: j["v"] as int,
    nonceB64: j["nonce"] as String,
    ciphertextB64: j["ciphertext"] as String,
    tagB64: j["tag"] as String,
  );
}

class CryptoBox {
  static final AesGcm _aes = AesGcm.with256bits();

  static Future<SecuredPayload> encryptString(String plaintext, SecretKey key) async {
    final nonce = _aes.newNonce();
    final clearBytes = Uint8List.fromList(utf8.encode(plaintext));

    final box = await _aes.encrypt(clearBytes, secretKey: key, nonce: nonce);

    return SecuredPayload(
      v: 1,
      nonceB64: base64Encode(box.nonce),
      ciphertextB64: base64Encode(box.cipherText),
      tagB64: base64Encode(box.mac.bytes),
    );
  }

  static Future<String> decryptToString(SecuredPayload payload, SecretKey key) async {
    final box = SecretBox(
      base64Decode(payload.ciphertextB64),
      nonce: base64Decode(payload.nonceB64),
      mac: Mac(base64Decode(payload.tagB64)),
    );

    final clear = await _aes.decrypt(box, secretKey: key);
    return utf8.decode(clear);
  }
}

// ─────────────────────────────── SAMPLE DATA ────────────────────────────────
const String sampleType2QuillHtml = r'''
<p><span class="ql-formula" data-value="\begin{aligned} &amp;\text{ধাপ ১: } \quad \text{দেওয়া আছে, P বিন্দুর ভুজ = 4।} \\ &amp;\text{ধরি, P বিন্দুর কোটি = } k \text{।} \\ &amp;\text{সুতরাং, P বিন্দুর স্থানাঙ্ক } (4, k) \text{।} \\[10pt] &amp;\text{ধাপ ২: } \quad \text{আমরা জানি, কোনো বিন্দুর x-অক্ষ থেকে দূরত্ব হলো ঐ বিন্দুর কোটির পরম মান} \\ &amp;\text{এবং y-অক্ষ থেকে দূরত্ব হলো ঐ বিন্দুর ভুজের পরম মান।} \\ &amp;\therefore \text{ P বিন্দুর x-অক্ষ হতে দূরত্ব = } |k| \\ &amp;\text{এবং P বিন্দুর y-অক্ষ হতে দূরত্ব = } |4| = 4 \text{।} \\[10pt] &amp;\text{ধাপ ৩: } \quad \text{প্রশ্নমতে, P বিন্দুর x-অক্ষ হতে দূরত্ব, y-অক্ষ হতে দূরত্বের দ্বিগুণ।} \\ &amp;\text{অর্থাৎ, } |k| = 2 \times 4 \\ &amp;\Rightarrow |k| = 8 \\ &amp;\Rightarrow k = \pm 8 \text{।} \\[10pt] &amp;\text{ধাপ ৪: } \quad \text{অতএব, P বিন্দুর নির্ণেয় স্থানাঙ্ক } (4, 8) \text{ অথবা } (4, -8) \text{।} \end{aligned}">﻿<span contenteditable="false"><span class="katex"><span class="katex-mathml"><math xmlns="http://www.w3.org/1998/Math/MathML"></math></span><span class="katex-html" aria-hidden="true"></span></span></span>﻿</span></p>
''';