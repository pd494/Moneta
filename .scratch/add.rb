require 'xcodeproj'
p = Xcodeproj::Project.open('src/ui/Moneta.xcodeproj')
app = p.targets.find { |t| t.name == 'MonetaApp' }
t = p.new_target(:ui_test_bundle, 'BarUITests', :ios, '26.0')
t.add_file_references(Dir['.scratch/*.swift'].map { |f| p.main_group.new_file(File.expand_path(f)) })
t.add_dependency(app)
t.build_configurations.each { |c| c.build_settings.merge!('TEST_TARGET_NAME' => 'MonetaApp', 'PRODUCT_BUNDLE_IDENTIFIER' => 'app.moneta.ios.uitests', 'GENERATE_INFOPLIST_FILE' => 'YES', 'SWIFT_VERSION' => '6.0', 'PRODUCT_NAME' => 'BarUITests', 'CODE_SIGNING_ALLOWED' => 'NO') }
p.save
s = Xcodeproj::XCScheme.new
s.add_build_target(app)
s.add_test_target(t)
s.set_launch_target(app)
s.save_as(p.path, 'Bar', true)
