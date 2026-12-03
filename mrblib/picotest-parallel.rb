require "picotest"

module Picotest
  class Runner
    def run_parallel(jobs:)
      raise ArgumentError, "jobs must be a positive Integer" unless jobs.is_a?(Integer) && 0 < jobs
      scripts = []
      parallel_queue(@entries, scripts)
      running = []
      until scripts.empty? && running.empty?
        running << parallel_start(scripts.shift) while running.size < jobs && !scripts.empty?
        io = IO.select(running.map { |job| job[:io] })[0][0]
        job = running.find { |candidate| candidate[:io] == io }
        begin
          job[:output] << io.sysread(4096)
        rescue EOFError
          running.delete(job)
          parallel_finish(job)
        end
      end
      summarize
    ensure
      @test_classes.each do |klass|
        Object.send(:remove_const, klass.to_s) if Object.const_defined?(klass.to_s)
      end
    end

    def parallel_queue(entries, scripts)
      entries.each do |entry|
        if entry.is_a?(Array)
          parallel_queue(entry, scripts)
        else
          begin
            load entry
            parallel_classes.each do |klass|
              @result[klass.to_s] = empty_result
              scripts << { name: klass.to_s, entry: entry, file: parallel_script(klass, entry) }
            end
          rescue => e
            @load_crashes << { entry: entry, message: "#{e.class}: #{e.message}" }
          end
        end
      end
    end

    def parallel_classes
      classes = Object.constants.select { |c| c.to_s.end_with?("Test") }.map { |c| Object.const_get(c) }
      classes.reject! do |c|
        !c.class? || !c.ancestors.include?(Picotest::Test) || @test_classes.include?(c)
      end
      @test_classes += classes
      classes
    end

    def parallel_script(klass, entry)
      test = klass.new
      tmpfile = "#{@tmpdir}/#{klass.to_s}.rb"
      File.open(tmpfile, "w") do |f|
        f.puts "$LOAD_PATH.clear; $LOAD_PATH << '#{@load_path}'" if @load_path
        f.puts <<~KERNEL
          module Kernel
            alias :require_original :require
            def require(name)
              return require_original(name)
            rescue LoadError => e
            end
          end
        KERNEL
        f.puts "require 'picotest'"
        f.puts <<~PICOTEST_COMPAT
          class Picotest::Test
            def femtoruby?
              (ENV['RUBY'] || ENV['PICORUBY_COMMAND'] || "").include?("femtoruby")
            end
            def picoruby?
              !femtoruby?
            end
            def wasm?
              RUBY_PLATFORM.include?("wasm")
            end
          end
        PICOTEST_COMPAT
        @load_files.each do |file|
          embed_source(f, file)
        end
        f.puts "require '#{@require_name}'" if @require_name
        embed_source(f, entry)
        f.puts "my_test = #{klass}.new"
        f.puts "puts"
        f.puts "print 'From #{entry}:'"
        test.list_tests.each do |t|
          f.puts "puts"
          f.puts "print '  #{klass.to_s}##{t} '"
          f.puts "begin"
          f.puts "  my_test.setup"
          f.puts "  my_test.#{t}"
          f.puts "rescue Picotest::Skip => e"
          f.puts "  my_test.report_skip({method: '#{t}', reason: e.message})"
          f.puts "rescue => e"
          f.puts "  my_test.report_exception({method: '#{t}', raise_message: e.message})"
          f.puts "ensure"
          f.puts "  begin"
          f.puts "    my_test.teardown"
          f.puts "  rescue => e"
          f.puts "    my_test.report_exception({method: '#{t}', raise_message: \"teardown \#{e.class}: \#{e.message}\"})"
          f.puts "  end"
          f.puts "  my_test.clear_doubles"
          f.puts "end"
        end
        f.puts "puts"
        f.print 'puts "', SEPARATOR, '"', "\n"
        f.puts "puts JSON.generate(my_test.result)"
        f.puts "if RUBY_PLATFORM.include?(\"wasm\") && defined?(JS)"
        f.puts "  JS.eval(\"globalThis.__picotestDone = true\")"
        f.puts "end"
      end
      tmpfile
    end

    def parallel_start(script)
      error_file = "#{@tmpdir}/#{script[:name]}_error"
      error = File.open(error_file, "w")
      cmd = "#{@ruby_path} #{script[:file]}"
      script.merge(cmd: cmd, error: error, error_file: error_file,
                   io: IO.popen(cmd, err: error.fileno), output: "")
    end

    def parallel_finish(job)
      job[:io].close
      status = $?.is_a?(Integer) ? $? : $?.exitstatus
      job[:error].close
      puts "Running: #{job[:cmd]}"
      outputs = job[:output].split(SEPARATOR)
      print Picotest::RESET
      puts outputs[0]
      print Picotest::RESET
      if outputs[1].nil?
        @result[job[:name]]["crashes"] << "Test runner exited before emitting Picotest result JSON"
      else
        begin
          @result[job[:name]] = JSON.parse(outputs[1])
        rescue JSON::JSONError => e
          @result[job[:name]]["crashes"] << "Picotest result JSON is broken: #{e.message}"
        end
      end
      return if status == 0
      @load_crashes << {
        entry: job[:entry],
        message: "RuntimeError: Crash in running #{job[:name]} tests. See #{job[:error_file]} for details."
      }
    end
  end
end
