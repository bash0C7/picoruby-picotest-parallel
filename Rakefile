require "tmpdir"

PICORUBY_REPO = "https://github.com/picoruby/picoruby.git"
PICORUBY_COMMIT = "d7953f109e3856b588ce7883b7ac702f63a2aec7"
PICORUBY_DIR = File.join(__dir__, "vendor", "picoruby")
TEST_CONFIG = File.join(__dir__, "build_config", "test.rb")
TEST_VM = File.join(PICORUBY_DIR, "build", "picotest-parallel-test", "bin", "picoruby")

def picoruby_complete?(dir)
  `git -C #{dir} rev-parse HEAD 2>/dev/null`.strip == PICORUBY_COMMIT &&
    `git -C #{dir} status --porcelain 2>&1`.empty? &&
    `git -C #{dir} submodule status --recursive 2>&1`.lines.none? { |line| line.start_with?("-") }
end

desc "fetch PicoRuby at the pinned commit into vendor/picoruby"
task :picoruby do
  next if picoruby_complete?(PICORUBY_DIR)

  source = ENV["PICORUBY_SOURCE"].to_s
  raise "PICORUBY_SOURCE is not a complete checkout at #{PICORUBY_COMMIT}" unless source.empty? || picoruby_complete?(source)

  rm_rf PICORUBY_DIR
  unless source.empty?
    mkdir_p PICORUBY_DIR
    (Dir.children(source) - ["build"]).each do |name|
      sh "cp", (RUBY_PLATFORM.include?("darwin") ? "-cR" : "-R"), File.join(source, name), PICORUBY_DIR
    end
    sh "git", "-C", PICORUBY_DIR, "checkout", "--quiet", "--", "build/.gitignore"
    next
  end

  sh "git", "clone", "--quiet", "--no-checkout", "--depth", "1", PICORUBY_REPO, PICORUBY_DIR
  sh "git", "-C", PICORUBY_DIR, "fetch", "--quiet", "--depth", "1", "origin", PICORUBY_COMMIT
  sh "git", "-C", PICORUBY_DIR, "checkout", "--quiet", PICORUBY_COMMIT
  sh "git", "-C", PICORUBY_DIR, "submodule", "update", "--init", "--depth", "1", "--recursive"
  raise "vendor/picoruby is incomplete after the fetch" unless picoruby_complete?(PICORUBY_DIR)
end

desc "build the PicoRuby VM with this gem"
task build: :picoruby do
  sh({ "MRUBY_CONFIG" => TEST_CONFIG }, "rake", chdir: PICORUBY_DIR)
end

desc "run the picotest suite, which runs run_parallel on the PicoRuby VM and on CRuby"
task test: :build do
  require File.join(PICORUBY_DIR, "mrbgems", "picoruby-picotest", "mrblib", "picotest.rb")
  ENV["RUBY"] = TEST_VM
  ENV["CRUBY"] = RbConfig.ruby
  ENV["PICOTEST_PARALLEL_ROOT"] = __dir__
  tmpdir = Dir.mktmpdir
  failures = Picotest::Runner.new(File.join(__dir__, "test"), tmpdir: tmpdir).run
  rm_rf tmpdir
  exit 1 unless failures.zero?
end

task default: :test
