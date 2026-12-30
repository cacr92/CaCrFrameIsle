# frozen_string_literal: true

require "json"

# Xcode 枚举只给出函数。设备摘要与结果树来自同一次运行，均无法证明每组实参都执行过。
module TestArguments
  module_function

  PROFILES = %w[compare time allocations leaks guard zombies].map { |tool| "profile-#{tool}" }.freeze

  def values(list)
    list.split(",", -1).map do |item|
      value = item.strip
      case value
      when /\A(?:true|false|nil|\d+|"[^"\\]*")\z/ then value
      when /\A(?:UTType)?\.(heic|png|tiff)\z/ then "public.#{$1}"
      else raise "尚不支持的测试实参 #{value}，请补充清单解析和回归样本"
      end
    end.sort
  end

  # 只接受项目当前使用的单参数字面量列表。遇到新语法时停止，避免静默漏检。
  def declarations(files = Dir["CaCrFrameIsleTests/**/*.swift"])
    expected = {}
    files.each do |file|
      source = File.read(file, encoding: "UTF-8")
      suite = nil
      source.scan(/\b(?:struct|extension)\s+(\w+Tests)\s*\{|@Test\b/) do |name,|
        if name
          suite = name
          next
        end
        signature = /\G\s*(?:\(\s*arguments:\s*\[([^\]]+)\](?: as \[Bool\?\])?\s*\))?\s*func\s+(\w+)\s*\(/
        test = signature.match(source, Regexp.last_match.end(0))
        raise "#{file} 中有无法识别的测试声明" unless suite && test
        key = "#{suite}/#{test[2]}"
        raise "测试名称重复 #{key}" if expected.key?(key)
        expected[key] = test[1] ? values(test[1]) : []
      end
    end
    raise "没有读取到测试声明" if expected.empty?
    expected
  end

  def collect(nodes, actual, errors)
    nodes.each do |node|
      children = node.fetch("children", [])
      if node["nodeType"] == "Test Case"
        key = node.fetch("nodeIdentifier").split("(").first
        errors << "测试执行重复 #{key}" if actual.key?(key)
        ([node] + children.select { |c| c["nodeType"] == "Arguments" }).each do |item|
          result = item["result"]
          next if result.nil? || result == "Passed"
          errors << "#{key} #{item["name"]} 结果为 #{result}"
        end
        actual[key] = children.select { |c| c["nodeType"] == "Arguments" }.map { |c| c.fetch("name") }.sort
      else
        collect(children, actual, errors)
      end
    end
  end

  def verify(expected, mode, tree)
    actual = {}
    errors = []
    collect(tree.fetch("testNodes"), actual, errors)
    selected = expected.select do |key, _|
      next key == "ViewerTests/profileChapterPlayback" if PROFILES.include?(mode)
      !%w[unit ui].include?(mode) || (mode == "ui") == key.start_with?("ViewerTests/")
    end
    (selected.keys | actual.keys).each do |key|
      next if selected[key] == actual[key]
      errors << "#{key} 参数不符，预期 #{selected[key].inspect}，实际 #{actual[key].inspect}"
    end
    raise errors.map { |error| "#{mode} #{error}" }.join("\n") unless errors.empty?
  end

  # 单组报告缺失、损坏或参数不符都不应阻止检查后面的组。
  def verify_runs(expected, mode, directory, started: nil)
    errors = []
    modes = mode == "test-all" ? %w[unit ui test asan tsan ubsan malloc] : [mode]
    modes = PROFILES if mode == "profile"
    modes.each do |suite|
      path = File.join(directory, "#{suite}-cases.json")
      if (started && !started.include?(suite)) || !File.file?(path)
        errors << "#{suite} 未取得本轮测试结果，无法核对执行清单"
        next
      end
      begin
        verify(expected, suite, JSON.parse(File.read(path)))
        puts "#{suite} 测试函数及各组实参核对通过"
      rescue RuntimeError, JSON::ParserError, SystemCallError, KeyError, TypeError, NoMethodError => error
        errors << "#{suite} 核对失败，#{error.message}"
      end
    end
    errors
  end
end

if $PROGRAM_NAME == __FILE__
  mode = ARGV.fetch(0)
  expected = TestArguments.declarations
  runs = []
  started = []
  STDOUT.sync = true
  IO.popen(["./script/check.sh", mode]) do |io|
    io.each_line do |line|
      print line
      runs << File.join($1, "artifacts") if line.chomp =~ %r{\A测试结果 (.+/cacrframeisle/[\w-]+)\z}
      started << $1 if line.chomp =~ /\A本轮托管测试 (unit|ui|test|asan|tsan|ubsan|malloc)\z/
    end
  end
  status = $?.exitstatus || 1
  hosted = ENV["GITHUB_ACTIONS"] == "true" && ENV["RUNNER_ENVIRONMENT"] == "github-hosted"
  runs << ".build/reports" if hosted && runs.empty? && !started.empty?
  errors = if runs.size != 1
             ["未能唯一定位本轮测试结果"]
           elsif expected != TestArguments.declarations
             ["测试排队期间参数清单已变更"]
           else
             TestArguments.verify_runs(expected, mode, runs.first, started: hosted ? started : nil)
           end
  errors.each { |error| warn error }
  exit status unless status.zero?
  exit 1 unless errors.empty?
end
