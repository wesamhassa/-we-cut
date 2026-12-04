import '../lib/services/transcription_service.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

void main() {
  final result = TranscriptionResult.fromJson({
    'text': 'السلام عليكم',
    'segments': [
      {'start': 0.125, 'end': 2.5, 'text': 'السلام'},
      {'start': 3661.01, 'end': 3662.2, 'text': 'عليكم'},
    ],
  });
  check(result.export('txt') == 'السلام عليكم', 'Plain text');
  check(result.export('srt').contains('00:00:00,125 --> 00:00:02,500'), 'SRT milliseconds');
  check(result.export('srt').contains('01:01:01,010 --> 01:01:02,200'), 'SRT hours');
  check(result.export('vtt').startsWith('WEBVTT\n\n'), 'VTT header');
  check(result.export('vtt').contains('00:00:00.125 --> 00:00:02.500'), 'VTT timestamps');
  var rejected = false;
  try { TranscriptionResult.fromJson({'text':'نص','segments':[{'start':2,'end':1,'text':'نص'}]}); }
  on FormatException { rejected = true; }
  check(rejected, 'Invalid timing must fail');
  check(result.shift(500).segments.first.startMs == 625, 'Shift timing');
  check(result.withSegments([const TranscriptSegment(0,1000,'نص جديد')]).text == 'نص جديد', 'Edited text');
  rejected = false;
  try { result.shift(-500); } on FormatException { rejected = true; }
  check(rejected, 'Reject negative shift');
  check(result.activeSegmentAt(124) == -1, 'Before cue');
  check(result.activeSegmentAt(125) == 0, 'Start boundary');
  check(result.activeSegmentAt(2499) == 0, 'Inside cue');
  check(result.activeSegmentAt(2500) == -1, 'Exclusive end');
  check(result.activeSegmentAt(3661010) == 1, 'Long recording cue');
  print('Transcript serialization checks passed');
}
