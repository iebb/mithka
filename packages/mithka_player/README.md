# Mithka player

The player hosts a Flutter `video_player` surface and app-provided controls.
Chat supplies a borrowed controller and handles recovery. A separate desktop
window supplies a source and the player owns that controller.

The slider, source and control types, thumbnail cache and desktop helpers
derive from the Mithka contributors' player at `803a8c29`. Native
picture-in-picture support derives from `89c57224` in the same repository
([source history](https://github.com/iebb/cineplay)). See LICENSE.

The native thumbnail plugin is kept separately under
`third_party/fc_native_video_thumbnail` with its own license. This variant
does not link a host FFmpeg installation on Linux.
