import 'dart:async';
import 'dart:convert';
import '../services/transcript_draft.dart';
import '../services/transcript_library.dart';
import 'dart:io';
import 'timing_editor.dart';
import 'account_screen.dart';
import 'video_panel_screen.dart';
import '../services/transcription_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class TranscriptPanelScreen extends StatefulWidget {
  const TranscriptPanelScreen({super.key});
  @override
  State<TranscriptPanelScreen> createState() => _TranscriptPanelScreenState();
}

class _TranscriptPanelScreenState extends State<TranscriptPanelScreen> {
  final _text = TextEditingController();
  String _format = 'txt';
  TranscriptionResult? _result;
  String? _audioPath;
  bool _edited = false;
  String _status = 'يمكنك كتابة النص أو استيراد ملف تفريغ.';
  bool _busy = false;
  bool _dirty = false;
  static const _limit = 2 * 1024 * 1024;

  bool _restoring = true;
  bool _saving = false;
  bool _saveFailed = false;
  bool _pending = false;
  Timer? _saveTimer;
  Future<void> _writes = Future.value();
  Future<File> _draftFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File(dir.path + '/WE_CUT/transcript-draft.json');
  }
  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }
  Future<void> _restore() async {
    try {
      final draft = await TranscriptDraft.load(await _draftFile());
      if (!mounted || draft == null) return;
      setState(() {
        _text.text = draft.text;
        _format = draft.format;
        _edited = draft.edited;
        _result = draft.result;
        _dirty = false;
        _status = 'تم استرداد آخر مسودة محلية. اختر التسجيل مجدداً عند الحاجة.';
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر استرداد المسودة المحلية.');
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }
  void _scheduleSave() {
    if (_restoring) return;
    _pending = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () { unawaited(_saveDraft()); });
  }
  Future<void> _saveDraft() {
    _saveTimer?.cancel();
    if (!_pending) return _writes;
    _pending = false;
    final draft = TranscriptDraft(text:_text.text,format:_format,edited:_edited,result:_result);
    if (mounted) setState(() => _saving = true);
    _writes = _writes.then((_) async {
      try {
        await draft.save(await _draftFile());
        if (mounted) setState(() => _saveFailed = false);
      } catch (_) {
        if (mounted) setState(() { _saveFailed = true; _pending = true; });
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    });
    return _writes;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || _restoring) return;
    setState(() => _busy = true);
    try { await action(); }
    catch (_) { if (mounted) setState(() => _status = 'تعذر إتمام العملية. تحقق من الملف وحاول مجدداً.'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<bool> _confirmReplace() async {
    if (!_dirty || _text.text.trim().isEmpty) return true;
    return await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('استبدال النص الحالي؟'),
      content: const Text('احفظ أو شارك تعديلاتك قبل استيراد نص آخر.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('استبدال')),
      ],
    )) ?? false;
  }

  Future<void> _import() async {
    if (!await _confirmReplace() || !mounted) return;
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['txt', 'srt', 'vtt'], allowMultiple: false);
    if (picked == null || !mounted) return;
    final entry = picked.files.single;
    final path = entry.path;
    if (path == null || entry.size > _limit) {
      setState(() => _status = 'اختر ملف نص UTF-8 لا يتجاوز 2 ميجابايت.');
      return;
    }
    final file = File(path);
    if (await file.length() > _limit) throw const FormatException('size');
    final bytes = await file.readAsBytes();
    if (bytes.length > _limit) throw const FormatException('size');
    final value = utf8.decode(bytes).replaceFirst(RegExp(r'^\uFEFF'), '');
    final format = (entry.extension ?? 'txt').toLowerCase();
    if (!mounted) return;
    setState(() {
      _text.text = value;
      _result = null;
      _audioPath = null;
      _edited = false;
      _format = ['txt','srt','vtt'].contains(format) ? format : 'txt';
      _dirty = false;
      _status = 'تم استيراد النص. راجع التوقيتات قبل المشاركة.';
    });
    _scheduleSave();
  }

  Future<void> _cloudSave() async {
    if (!AccountScreen.signedIn) {
      setState(() => _status = 'سجل الدخول من حساب WE CUT أولاً.');
      return;
    }
    if (_text.text.trim().isEmpty) return;
    final snapshot = TranscriptDraft(text: _text.text, format: _format, edited: _edited, result: _result).toJson();
    if (utf8.encode(jsonEncode(snapshot)).length > 1500000) {
      setState(() => _status = 'المسودة كبيرة للحفظ السحابي.');
      return;
    }
    final title = TextEditingController();
    String? name;
    try {
      name = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('حفظ نسخة سحابية'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('سيُرسل النص والتوقيتات إلى حسابك في Supabase، دون رفع التسجيل الصوتي.'),
          TextField(controller: title, maxLength: 120, decoration: const InputDecoration(labelText: 'اسم المشروع')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, title.text.trim()), child: const Text('حفظ')),
        ],
      ));
    } finally { title.dispose(); }
    if (!mounted || name == null || name.isEmpty) return;
    await AccountScreen.cloudRequest('POST', body: {'title': name, 'snapshot': snapshot});
    if (mounted) setState(() => _status = 'تم حفظ نسخة سحابية.');
  }

  Future<void> _cloudOpen() async {
    if (!AccountScreen.signedIn) {
      setState(() => _status = 'سجل الدخول من حساب WE CUT أولاً.');
      return;
    }
    final rows = await AccountScreen.cloudRequest('GET');
    if (!mounted) return;
    if (rows is! List) throw const FormatException();
    if (rows.isEmpty) {
      setState(() => _status = 'لا توجد نسخ سحابية.');
      return;
    }
    final selected = await showDialog<Map>(context: context, builder: (ctx) => SimpleDialog(
      title: const Text('أحدث 10 نسخ سحابية'),
      children: rows.whereType<Map>().map((row) => SimpleDialogOption(
        onPressed: () => Navigator.pop(ctx, row), child: Text(row['title'].toString()),
      )).toList(),
    ));
    if (!mounted || selected == null) return;
    final draft = TranscriptDraft.fromJson(selected['snapshot']);
    if (!await _confirmReplace() || !mounted) return;
    setState(() {
      _text.text = draft.text;
      _format = draft.format;
      _edited = draft.edited;
      _result = draft.result;
      _audioPath = null;
      _dirty = true;
      _status = 'تم استرداد النسخة السحابية. اختر التسجيل مجدداً عند الحاجة.';
    });
    _scheduleSave();
  }

  Future<void> _transcribe() async {
    if (!await _confirmReplace() || !mounted) return;
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['mp3','wav','m4a','aac','ogg','flac','mp4','webm'], allowMultiple: false);
    if (picked == null || !mounted) return;
    final entry = picked.files.single;
    if (entry.path == null || entry.size > TranscriptionService.maxAudioBytes) {
      setState(() => _status = 'اختر ملفاً لا يتجاوز 100 ميجابايت.');
      return;
    }
    String endpoint = '', token = '';
    bool useOpenAI = false;
    final approved = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('التفريغ عبر خادمك'),
      content: StatefulBuilder(builder: (context, updateDialog) => SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('سيُرسل التسجيل إلى الخادم الذي تحدده فقط. استخدم خادماً موثوقاً واتصال HTTPS.'),
        TextField(keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'رابط الخادم HTTPS'), onChanged: (v) => endpoint = v.trim()),
        const SizedBox(height: 8),
        TextField(obscureText: true, autocorrect: false, enableSuggestions: false, decoration: const InputDecoration(labelText: 'رمز الوصول للخادم'), onChanged: (v) => token = v.trim()),
        SwitchListTile(value: useOpenAI, onChanged: (v) => updateDialog(() => useOpenAI = v), title: const Text('OpenAI — نص فقط'), subtitle: const Text('يتطلب إعداد المفتاح على الخادم. يُرسل التسجيل إلى OpenAI وقد تُحسب رسوم. الحد 25 MB. أوقف الخيار للحصول على توقيتات Whisper.')),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('أوافق وأرسل التسجيل')),
      ],
    ));
    if (approved != true || !mounted) return;
    setState(() => _status = 'جاري رفع الملف ومعالجة الصوت...');
    final result = await TranscriptionService.transcribe(
      endpoint: endpoint, token: token, file: File(entry.path!), useOpenAI: useOpenAI,
      onProgress: (fraction) { if (mounted) setState(() => _status = fraction >= 1 ? 'اكتمل رفع الملف؛ جاري التفريغ على الخادم...' : 'رفع التسجيل: ${(fraction * 100).floor()}%'); },
    );
    if (!mounted) return;
    setState(() {
      _result = result;
      _audioPath = entry.path;
      _edited = false;
      _text.text = result.text;
      _format = 'txt';
      _dirty = true;
      _status = result.segments.isEmpty ? 'اكتمل التفريغ النصي دون توقيتات. راجع النص قبل المشاركة.' : 'اكتمل التفريغ: ${result.segments.length} مقطعاً بتوقيتات. راجع النص قبل المشاركة.';
    });
    _scheduleSave();
  }

  Future<void> _editTimings() async {
    final result = _result;
    if (result == null || _edited || result.segments.isEmpty) return;
    final next = await Navigator.push<TranscriptionResult>(context, MaterialPageRoute(builder: (_) => TimingEditor(result: result, audioPath: _audioPath)));
    if (!mounted || next == null) return;
    setState(() { _result = next; _text.text = next.export(_format); _dirty = true; });
    _scheduleSave();
  }

  Future<void> _selectFormat(String format) async {
    final result = _result;
    if (result == null || _edited || result.segments.isEmpty) return;
    setState(() {
      _text.text = result.export(format);
      _format = format;
      _dirty = true;
    });
    _scheduleSave();
  }

  Future<TranscriptLibrary> _library() async {
    final dir = await getApplicationDocumentsDirectory();
    return TranscriptLibrary(Directory(dir.path + '/WE_CUT/transcript-projects'));
  }
  Future<void> _saveProject() async {
    if (_text.text.trim().isEmpty) return;
    String name = '';
    final ok = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ مشروع باسم'),
      content:TextField(maxLength:120,decoration:const InputDecoration(labelText:'اسم الخطبة أو المشروع'),onChanged:(v)=>name=v),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حفظ'))],
    ));
    if (!mounted || ok != true) return;
    final audio = _audioPath;
    bool include = false;
    if (audio != null && await File(audio).exists() && mounted) {
      include = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('حفظ التسجيل الأصلي؟'),
        content:const Text('سيتم نسخ التسجيل إلى مساحة التطبيق المحلية، وقد يستهلك حتى 100 ميجابايت إضافية.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('النص فقط')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حفظ التسجيل'))],
      )) ?? false;
    }
    if (!mounted) return;
    await (await _library()).save(name,TranscriptDraft(text:_text.text,format:_format,edited:_edited,result:_result),audioPath:include?audio:null);
    if (mounted) setState(()=>_status='تم حفظ نسخة مستقلة من المشروع.');
  }
  Future<void> _openProject() async {
    final library = await _library();
    var items = await library.list();
    if (!mounted) return;
    String query = '';
    bool working = false;
    final selected = await showDialog<SavedTranscript>(context:context,builder:(ctx)=>StatefulBuilder(builder:(dialog,refresh){
      final shown = items.where((x)=>x.name.toLowerCase().contains(query.toLowerCase())).toList();
      Future<void> action(Future<void> Function() task) async {
        if (working) return;
        refresh(()=>working=true);
        try { await task(); items=await library.list(); }
        catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تعذر تنفيذ عملية المشروع'))); }
        finally { if (dialog.mounted) refresh(()=>working=false); }
      }
      return AlertDialog(
        title:const Text('مكتبة المشاريع'),
        content:SizedBox(width:340,height:360,child:Column(children:[
          TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'بحث باسم المشروع'),onChanged:(v)=>refresh(()=>query=v)),
          if(working) const LinearProgressIndicator(),
          Expanded(child:shown.isEmpty?const Center(child:Text('لا توجد مشاريع مطابقة')):ListView.builder(itemCount:shown.length,itemBuilder:(_,i){
            final item=shown[i];
            return ListTile(title:Text(item.name),subtitle:Text(item.draft.format.toUpperCase()+(item.audioPath==null?'':' • تسجيل محفوظ')),
              onTap:working?null:()=>Navigator.pop(ctx,item),
              trailing:PopupMenuButton<String>(enabled:!working,onSelected:(choice)=>action(() async {
                if(choice=='rename') {
                  String name=item.name;
                  final ok=await showDialog<bool>(context:dialog,builder:(d)=>AlertDialog(title:const Text('إعادة التسمية'),content:TextFormField(initialValue:name,maxLength:120,onChanged:(v)=>name=v),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('حفظ'))]));
                  if(ok==true) await library.rename(item,name);
                } else if(choice=='delete') {
                  final ok=await showDialog<bool>(context:dialog,builder:(d)=>AlertDialog(title:const Text('حذف المشروع المحفوظ؟'),content:Text(item.name),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('حذف'))]));
                  if(ok==true) await library.remove(item);
                } else if(choice=='backup') {
                  final file=await library.backup(item,await getTemporaryDirectory());
                  await Share.shareXFiles([XFile(file.path)],subject:'WE CUT project backup');
                }
              }),itemBuilder:(_)=>const [
                PopupMenuItem(value:'rename',child:Text('إعادة التسمية')),
                PopupMenuItem(value:'backup',child:Text('نسخة احتياطية للنص والتوقيتات')),
                PopupMenuItem(value:'delete',child:Text('حذف')),
              ]));
          })),
        ])),
        actions:[
          TextButton(onPressed:working?null:()=>action(() async {
            final picked=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json'],allowMultiple:false);
            if(picked!=null && picked.files.single.path!=null) await library.restore(File(picked.files.single.path!));
          }),child:const Text('استيراد نسخة')),
          TextButton(onPressed:working?null:()=>Navigator.pop(ctx),child:const Text('إغلاق')),
        ],
      );
    }));
    if (!mounted || selected == null) return;
    if (_text.text.trim().isNotEmpty) {
      final ok = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('فتح المشروع واستبدال المسودة الحالية؟'),
        content:const Text('احفظ المسودة الحالية كمشروع مستقل إذا أردت الرجوع إليها.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('فتح'))],
      ));
      if (!mounted || ok != true) return;
    }
    final draft = selected.draft;
    setState(() {
      _text.text=draft.text; _format=draft.format; _edited=draft.edited;
      _result=draft.result; _audioPath=selected.audioPath; _dirty=true;
      _status='تم فتح المشروع. اختر التسجيل للمعاينة عند الحاجة.';
    });
    _scheduleSave();
  }

  Future<void> _sendToVideo() async {
    final result = _result;
    final String value;
    if (_format == 'srt') {
      value = _text.text;
    } else if (!_edited && result != null && result.segments.isNotEmpty) {
      value = result.export('srt');
    } else {
      setState(() => _status = 'يلزم نص SRT أو تفريغ بتوقيتات لإرساله إلى الفيديو.');
      return;
    }
    if (value.trim().isEmpty || utf8.encode(value).length > _limit) return;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(docs.path + '/WE_CUT/subtitles');
    await dir.create(recursive:true);
    final file = await File(dir.path + '/transfer-' + DateTime.now().microsecondsSinceEpoch.toString() + '.srt').writeAsString(value,flush:true);
    await _saveDraft();
    if (!mounted) return;
    await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>VideoPanelScreen(initialSubtitlePath:file.path)));
  }

  Future<void> _share() async {
    final value = _text.text;
    if (value.trim().isEmpty || utf8.encode(value).length > _limit) {
      setState(() => _status = 'أدخل نصاً غير فارغ لا يتجاوز 2 ميجابايت.');
      return;
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/we-cut-transcript-${DateTime.now().millisecondsSinceEpoch}.$_format');
    await file.writeAsString(value, flush: true);
    await Share.shareXFiles([XFile(file.path)], subject: 'WE CUT - تفريغ');
    if (mounted) setState(() => _status = 'تم فتح نافذة المشاركة.');
  }

  @override
  void dispose() { _saveTimer?.cancel(); _text.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_dirty && !_busy && !_restoring && !_saving && !_pending && !_saveFailed,
    onPopInvokedWithResult: (didPop, result) async {
      if (didPop || _busy || _restoring) return;
      await _saveDraft();
      if (!context.mounted) return;
      if (_saveFailed) { setState(() => _status = 'تعذر حفظ المسودة. حاول مجدداً أو شارك النص قبل الخروج.'); return; }
      if (context.mounted) {
        setState(() => _dirty = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) Navigator.of(context).pop();
        });
      }
    },
    child: Scaffold(
      appBar: AppBar(title: const Text('محرر التفريغ العربي'), actions:[IconButton(tooltip:'حفظ مشروع باسم',onPressed:_busy||_restoring?null:()=>_run(_saveProject),icon:const Icon(Icons.save)),IconButton(tooltip:'مكتبة المشاريع',onPressed:_busy||_restoring?null:()=>_run(_openProject),icon:const Icon(Icons.folder_special))]),
      body: _restoring ? const Center(child:CircularProgressIndicator()) : SafeArea(child: Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('حرّر النص محلياً أو حوّل الصوت إلى نص عبر خادم HTTPS تختاره. لا يُرفع أي تسجيل إلا بموافقتك.'),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(onPressed: _busy || _restoring ? null : () => _run(_cloudSave), icon: const Icon(Icons.cloud_upload), label: const Text('حفظ نسخة سحابية')),
            OutlinedButton.icon(onPressed: _busy || _restoring ? null : () => _run(_cloudOpen), icon: const Icon(Icons.cloud_download), label: const Text('استعادة نسخة سحابية')),
            FilledButton.icon(onPressed: _busy ? null : () => _run(_transcribe), icon: const Icon(Icons.record_voice_over), label: const Text('تحويل الصوت إلى نص')),
            FilledButton.icon(onPressed: _busy ? null : () => _run(_import), icon: const Icon(Icons.folder_open), label: const Text('استيراد')),
            OutlinedButton.icon(onPressed: _busy ? null : () => _run(() async {
              await Clipboard.setData(ClipboardData(text: _text.text));
              if (mounted) setState(() => _status = 'تم نسخ النص.');
            }), icon: const Icon(Icons.copy), label: const Text('نسخ')),
            OutlinedButton.icon(onPressed: _busy || !(_format == 'srt' || (!_edited && (_result?.segments.isNotEmpty ?? false))) ? null : () => _run(_sendToVideo), icon: const Icon(Icons.movie), label: const Text('إرسال الترجمة للفيديو')),
            OutlinedButton.icon(onPressed: _busy ? null : () => _run(_share), icon: const Icon(Icons.share), label: const Text('مشاركة ملف')),
          ]),
          const SizedBox(height: 8),
          Text(_status),
          Text(_saveFailed ? 'تعذر الحفظ المحلي' : _saving || _pending ? 'جاري حفظ المسودة...' : 'حفظ المسودة محلياً مفعّل'),
          const SizedBox(height: 6),
          Text('صيغة الملف: ${_format.toUpperCase()}'),
          if (_result != null && _result!.segments.isNotEmpty && !_edited)
            Wrap(spacing: 8, children: ['txt', 'srt', 'vtt'].map((f) => ChoiceChip(label: Text(f.toUpperCase()), selected: _format == f, onSelected: _busy ? null : (_) => _selectFormat(f))).toList()),
          if (_result != null && _result!.segments.isNotEmpty && !_edited)
            OutlinedButton.icon(onPressed: _busy ? null : _editTimings, icon: const Icon(Icons.timer), label: const Text('تحرير الجمل والتوقيتات')),
          if (_edited && _result != null) const Text('تم تعديل النص؛ التبديل بين الصيغ معطّل للحفاظ على تعديلاتك. أعد التفريغ إذا أردت توقيتات جديدة.'),
          const SizedBox(height: 8),
          Expanded(child: TextField(
            controller: _text, enabled: !_busy, expands: true, maxLines: null, minLines: null,
            textAlignVertical: TextAlignVertical.top,
            decoration: const InputDecoration(hintText: 'اكتب أو ألصق النص هنا...'),
            onChanged: (_) { setState(() { _dirty = true; _edited = true; }); _scheduleSave(); },
          )),
        ],
      ))),
    ),
  );
}
