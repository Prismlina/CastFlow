# CastFlow original browser/HLS test
The 12-second silent test pattern was generated for CastFlow using FFmpeg's testsrc2 source. The four MPEG-TS segments contain H.264 video only; browser-demo.mp4 remuxes those same segments for the browser preview. No third-party movie, recording or music is included.

The app bundles the original playlist and segments and serves them from a private loopback HTTP origin. The local browser test creates a genuine blob URL of the MP4 in WKWebView and publishes an explicit HLS alternative only after Play. No hidden requests, browser-only media bytes or session credentials from third-party pages are extracted. The Cast sheet selects the original three English WebVTT cues automatically and serves them from the existing local subtitle server.

The required CI tests check the detector and browser fixture script using a simulated DOM, the actual native HTTP media and subtitle listeners using loopback, all four segment bytes, range/HEAD, WebVTT bytes/MIME/CORS, and unknown routes. They do not prove physical device rendering or third-party site compatibility.
