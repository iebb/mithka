Pod::Spec.new do |s|
  s.name             = 'mithka_player'
  s.version          = '0.1.0'
  s.summary          = 'Native Picture-in-Picture sessions for Mithka.'
  s.description      = <<-DESC
Picture-in-Picture playback handoff and restoration for macOS.
                       DESC
  s.homepage         = 'https://github.com/iebb/mithka'
  s.license          = { :type => 'BSD-3-Clause', :file => '../LICENSE' }
  s.author           = { 'Mithka contributors' => 'https://github.com/iebb/mithka' }
  s.source           = { :path => '.' }
  s.source_files     = 'mithka_player/Sources/mithka_player/**/*'
  s.frameworks       = 'AVFoundation', 'AVKit'
  s.dependency 'FlutterMacOS'
  s.platform         = :osx, '11.0'
  s.swift_version    = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
