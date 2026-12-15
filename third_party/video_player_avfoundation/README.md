Flutter's BSD-licensed video_player_avfoundation 2.11.1 from pub.dev, archive SHA-256 `436fd029bd1c1e303b2d95ebd76948893f3c28dab286e7235ba9dd7b22533bf0`. Retains the upstream Dart and Darwin plugin sources and license. The FVP prefix here stands for Flutter Video Player.

The only integration change is in FVPAVFactory.m. MithkaRangeLoader handles the app's loopback streams with small, validated byte ranges and cancels abandoned reads on seek. Other sources use the upstream factory unchanged.
