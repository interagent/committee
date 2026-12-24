# frozen_string_literal: true

lib = File.expand_path('lib', __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require 'committee/version'

Gem::Specification.new do |s|
  s.name          = "committee"
  s.version       = Committee::VERSION

  s.summary       = "A collection of Rack middleware to support JSON Schema."

  s.authors       = ["Brandur", "geemus (Wesley Beary)", "ota42y"]
  s.email         = ["brandur@mutelight.org", "geemus+github@gmail.com", "ota42y@gmail.com"]
  s.homepage      = "https://github.com/interagent/committee"
  s.license       = "MIT"

  s.executables << "committee-stub"
  s.files = Dir["{bin,lib,test}/**/*.rb"]

  s.required_ruby_version = ">= 2.7.0"

  s.add_dependency "json_schema", "~> 0.14", ">= 0.14.3"

  s.add_dependency "rack", ">= 1.5"
  s.add_dependency "openapi_parser", "~> 2.8"

  s.add_development_dependency "minitest", "~> 5.3"
  s.add_development_dependency "rack-test"
  s.add_development_dependency "rake", "~> 13.1"
  s.add_development_dependency "rspec-expectations", "~> 3.13"
  s.add_development_dependency "debug"
  # Its prebuilt gems support these versions. The tests that need it are skipped on others.
  s.add_development_dependency "jsonschema_rs" if RUBY_VERSION.to_f.between?(3.3, 4.0)
  s.add_development_dependency "rubocop"
  s.add_development_dependency "rubocop-performance"
  s.add_development_dependency "simplecov"

  s.metadata = { "bug_tracker_uri" => "https://github.com/interagent/committee/issues", "changelog_uri" => "https://github.com/interagent/committee/blob/master/CHANGELOG.md", "rubygems_mfa_required" => "true", "source_code_uri" => "https://github.com/interagent/committee" }
end
