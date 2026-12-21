# WE CUT – Visual effects and transitions

This implementation uses the FFmpeg filters already available in the application's FFmpegKit dependency and the existing video_player preview. It does not include proprietary editor assets, external executable plug-ins, downloadable code, or a new native dependency.

## Effects
The catalog is a finite allowlist. A stack contains up to eight typed effects, with integer strength 0–100 and optional source-time bounds. The renderer translates only these validated values into filters. An eight-second (maximum) preview uses the same filter order and source-time offsets at reduced output resolution. Original inputs are not overwritten.

Named presets store effect IDs, order and strength in local preferences; source-specific ranges are excluded. Unknown IDs and malformed settings are rejected. No external pack import is enabled by this change.

## Transitions
Choose one transition for each adjacent pair (2–8 clips) and 200–2000 ms duration for non-cut transitions. Clips are normalized to a common frame rate (30 fps), dimensions and stereo 48 kHz audio. Silent clips are padded with silence. The planner rejects overlaps that consume an entire clip. The rendered duration is the sum of clip lengths minus transition overlaps. A boundary preview uses a short tail and head, not the entire project.

Final output is H.264/AAC MP4. The existing professional export screen can transcode the result. Preview files are deleted after use. Native cancellation is scoped to the individual session. Full multi-track compositing, live GPU shaders, and importing third-party effect packs are later work.

## Sources and licensing
- FFmpeg filter documentation: https://ffmpeg.org/ffmpeg-filters.html
- FFmpeg licensing considerations: https://ffmpeg.org/legal.html
- Existing video player dependency: https://pub.dev/packages/video_player

No third-party LUTs, animations or fonts were added. The exact native FFmpeg build and redistribution obligations should be checked before release; packaging of a new native dependency is not part of this change.
