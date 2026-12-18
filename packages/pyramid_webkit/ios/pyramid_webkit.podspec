Pod::Spec.new do |s|
  s.name             = 'pyramid_webkit'
  s.version          = '1.0.0'
  s.summary          = 'Moteur WKWebView natif de PyramidBrowser'
  s.description      = 'WKWebView, WKContentRuleList, WKUserScript et pont Flutter.'
  s.homepage         = 'https://example.com/pyramid'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Pyramid' => 'dev@pyramid.browser' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '14.0'
  s.swift_version    = '5.0'
  s.frameworks       = 'WebKit', 'UIKit'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
end
