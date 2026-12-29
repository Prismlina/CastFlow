# CastFlow original HLS test pattern
This 12-second silent test pattern was generated for CastFlow using FFmpeg's testsrc2 source. It contains no third-party movie, recording or music. Four independent three-second MPEG-TS segments contain H.264 video only.

The app bundles these five media files and serves them from a private loopback HTTP origin. The native relay fetches only those files and rewrites the playlist for the Cast receiver. The required end-to-end test checks the actual HTTP origin and relay without an external CDN, including exact segment bytes, byte ranges, HEAD and unknown-route rejection. This does not test physical Chromecast playback or browser-only streams.
