import 'package:flutter/material.dart';
import '../services/transcription_service.dart';

class TimingEditor extends StatefulWidget {
  const TimingEditor({super.key, required this.result});
  final TranscriptionResult result;
  @override
  State<TimingEditor> createState() => _TimingEditorState();
}
class _TimingEditorState extends State<TimingEditor> {
  late TranscriptionResult result = widget.result;
  void error() => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('التوقيت غير صالح أو يسبق الصفر أو ترتيب المقاطع.')));
  void shift(int ms) {
    try { final next = result.shift(ms); setState(() => result = next); }
    on FormatException { error(); }
  }
  Future<void> edit(int i) async {
    final cue = result.segments[i];
    String start = (cue.startMs / 1000).toStringAsFixed(3);
    String end = (cue.endMs / 1000).toStringAsFixed(3);
    String text = cue.text;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('المقطع ${i + 1}'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(initialValue:start, keyboardType:const TextInputType.numberWithOptions(decimal:true), decoration:const InputDecoration(labelText:'البداية بالثواني'), onChanged:(v)=>start=v),
        TextFormField(initialValue:end, keyboardType:const TextInputType.numberWithOptions(decimal:true), decoration:const InputDecoration(labelText:'النهاية بالثواني'), onChanged:(v)=>end=v),
        TextFormField(initialValue:text, maxLines:4, decoration:const InputDecoration(labelText:'النص'), onChanged:(v)=>text=v),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حفظ'))],
    ));
    if (ok != true || !mounted) return;
    try {
      final a=double.parse(start), b=double.parse(end);
      if(!a.isFinite || !b.isFinite || a<0 || b>86400 || b<=a) throw const FormatException('time');
      final items=result.segments.toList();
      items[i]=TranscriptSegment((a*1000).round(),(b*1000).round(),text.trim());
      final next=result.withSegments(items);
      setState(()=>result=next);
    } on FormatException { error(); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title:const Text('تحرير التوقيتات'),actions:[TextButton(onPressed:()=>Navigator.pop(context,result),child:const Text('اعتماد',style:TextStyle(color:Colors.white)))]),
    body: SafeArea(child:Column(children:[
      Wrap(spacing:8,children:[
        OutlinedButton(onPressed:()=>shift(-500),child:const Text('تقديم 0.5 ثانية')),
        OutlinedButton(onPressed:()=>shift(500),child:const Text('تأخير 0.5 ثانية')),
      ]),
      const Text('اضغط على الجملة لتعديل النص والبداية والنهاية.'),
      Expanded(child:ListView.builder(itemCount:result.segments.length,itemBuilder:(context,i){
        final cue=result.segments[i];
        return ListTile(title:Text(cue.text),subtitle:Text('${TranscriptionResult.timestamp(cue.startMs,true)} — ${TranscriptionResult.timestamp(cue.endMs,true)}',textDirection:TextDirection.ltr),trailing:const Icon(Icons.edit),onTap:()=>edit(i));
      })),
    ])),
  );
}
