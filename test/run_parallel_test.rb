module RunParallelScenarios
  def setup
    @dir = shell("mktemp -d").split("\n").first
    @tests = "#{@dir}/tests"
    shell("mkdir #{@tests} #{@dir}/tmp")
  end

  def teardown
    shell("rm -rf #{@dir}") if @dir
  end

  def shell(command)
    io = IO.popen(command)
    output = io.read
    io.close
    output
  end

  def write_test(name, source)
    File.open("#{@tests}/#{name}_test.rb", "w") { |f| f.print source }
  end

  def passing(name)
    "class #{name}Test < Picotest::Test\n  def test_runs\n    assert_true(true)\n  end\nend\n"
  end

  def waiting(name, path, create: nil)
    touch = create ? "    File.open(#{create.inspect}, 'w') { |f| f.print 'x' }\n" : ""
    "class #{name}Test < Picotest::Test\n  def test_runs\n#{touch}" \
      "    deadline = Time.now.to_f + 20\n" \
      "    sleep 0.05 while !File.exist?(#{path.inspect}) && Time.now.to_f < deadline\n" \
      "    assert_true(File.exist?(#{path.inspect}))\n  end\nend\n"
  end

  def run_parallel(jobs)
    script = "#{@dir}/run.rb"
    File.open(script, "w") do |f|
      f.puts "require 'picotest'"
      f.puts "require 'picotest-parallel'"
      f.puts "tests = #{@tests.inspect}"
      f.puts "entries = Dir.entries(tests).select { |name| name.end_with?('_test.rb') }.sort.map { |name| tests + '/' + name }"
      f.puts "exit Picotest::Runner.new(tests, tmpdir: #{"#{@dir}/tmp".inspect}, entries: entries).run_parallel(jobs: #{jobs})"
    end
    output = shell("#{runner_command} #{script} 2>&1")
    [output, $?]
  end

  def test_every_class_runs_exactly_once
    %w[A B C].each { |name| write_test(name.downcase, passing("Each#{name}")) }
    write_test("d", passing("EachD") + passing("EachE"))
    output, status = run_parallel(2)

    assert_equal(0, status)
    %w[A B C D E].each { |name| assert_equal(2, output.split("Each#{name}Test#test_runs").size) }
    assert_true(output.include?("Total: success: 5, failure: 0, exception: 0, crash: 0, crash in loading: 0"))
  end

  def test_two_jobs_run_two_classes_at_the_same_time
    write_test("a", waiting("Left", "#{@dir}/right", create: "#{@dir}/left"))
    write_test("b", waiting("Right", "#{@dir}/left", create: "#{@dir}/right"))
    output, status = run_parallel(2)

    assert_equal(0, status)
    assert_true(output.include?("Total: success: 2, failure: 0,"))
  end

  def test_a_free_job_starts_the_next_class_while_a_slow_one_is_still_running
    write_test("a", waiting("Slow", "#{@dir}/go"))
    write_test("b", passing("Quick"))
    write_test("c", "class LastTest < Picotest::Test\n  def test_runs\n" \
                    "    File.open(#{"#{@dir}/go".inspect}, 'w') { |f| f.print 'x' }\n    assert_true(true)\n  end\nend\n")
    output, status = run_parallel(2)

    assert_equal(0, status)
    assert_true(output.include?("Total: success: 3, failure: 0,"))
    assert_true(output.index("QuickTest#test_runs") < output.index("SlowTest#test_runs"))
    summary = output.split("Summary").last
    assert_true(summary.index("SlowTest:") < summary.index("QuickTest:"))
    assert_true(summary.index("QuickTest:") < summary.index("LastTest:"))
  end

  def test_a_class_whose_vm_exits_abnormally_is_counted_and_the_rest_still_run
    write_test("a", "class ExitTest < Picotest::Test\n  def test_runs\n    exit 3\n  end\nend\n" + passing("After"))
    output, status = run_parallel(2)

    assert_not_equal(0, status)
    assert_true(output.include?("Crash in running ExitTest tests"))
    assert_true(output.include?("AfterTest#test_runs"))
    assert_true(output.include?("Total: success: 1, failure: 0, exception: 0, crash: 1, crash in loading: 1"))
  end

  def test_a_class_whose_result_json_is_broken_is_counted_and_the_rest_still_run
    write_test("a", "class SplitTest < Picotest::Test\n  def test_runs\n    puts '----'\n    puts 'not json'\n" \
                    "    assert_true(true)\n  end\nend\n")
    write_test("b", passing("Later"))
    output, status = run_parallel(2)

    assert_not_equal(0, status)
    assert_true(output.include?("Picotest result JSON is broken"))
    assert_true(output.include?("Total: success: 1, failure: 0, exception: 0, crash: 1, crash in loading: 0"))
  end

  def test_a_file_that_fails_to_load_is_counted_and_the_rest_still_run
    write_test("a", "raise 'broken file'\n")
    write_test("b", passing("Loaded"))
    output, status = run_parallel(2)

    assert_not_equal(0, status)
    assert_true(output.include?("broken file"))
    assert_true(output.include?("Total: success: 1, failure: 0, exception: 0, crash: 0, crash in loading: 1"))
  end

  def test_one_job_runs_the_classes_one_after_another
    write_test("a", passing("First"))
    write_test("b", passing("Second"))
    output, status = run_parallel(1)

    assert_equal(0, status)
    assert_true(output.index("FirstTest#test_runs") < output.index("SecondTest#test_runs"))
  end

  def test_jobs_must_be_a_positive_integer
    write_test("a", passing("Never"))
    output, status = run_parallel(0)

    assert_not_equal(0, status)
    assert_true(output.include?("jobs must be a positive Integer"))
  end
end

class PicorubyRunParallelTest < Picotest::Test
  include RunParallelScenarios

  def runner_command
    ENV["RUBY"]
  end
end

class CrubyRunParallelTest < Picotest::Test
  include RunParallelScenarios

  def runner_command
    root = ENV["PICOTEST_PARALLEL_ROOT"]
    "#{ENV["CRUBY"]} -I #{root}/vendor/picoruby/mrbgems/picoruby-picotest/mrblib -I #{root}/mrblib"
  end
end
