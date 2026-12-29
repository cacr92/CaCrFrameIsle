# frozen_string_literal: true

require "json"

# Xcode 枚举只给出函数。设备摘要与结果树来自同一次运行，均无法证明每组实参都执行过。
module TestArguments
  module_function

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

  def collect(nodes, actual)
    nodes.each do |node|
      children = node.fetch("children", [])
      if node["nodeType"] == "Test Case"
        key = node.fetch("nodeIdentifier").split("(").first
        raise "测试执行重复 #{key}" if actual.key?(key)
        actual[key] = children.select { |c| c["nodeType"] == "Arguments" }.map { |c| c.fetch("name") }.sort
      else
        collect(children, actual)
      end
    end
  end

  def verify(expected, mode, tree)
    actual = {}
    collect(tree.fetch("testNodes"), actual)
    selected = expected.select do |key, _|
      !%w[unit ui].include?(mode) || (mode == "ui") == key.start_with?("ViewerTests/")
    end
    (selected.keys | actual.keys).each do |key|
      next if selected[key] == actual[key]
      raise "#{mode} #{key} 参数不符，预期 #{selected[key].inspect}，实际 #{actual[key].inspect}"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  mode = ARGV.fetch(0)
  expected = TestArguments.declarations
  runs = []
  STDOUT.sync = true
  IO.popen(["./script/check.sh", mode]) do |io|
    io.each_line do |line|
      print line
      runs << File.join($1, "artifacts") if line.chomp =~ %r{\A测试结果 (.+/cacrframeisle/[\w-]+)\z}
    end
  end
  exit($?.exitstatus || 1) unless $?.success?
  if runs.empty? && ENV["GITHUB_ACTIONS"] == "true" && ENV["RUNNER_ENVIRONMENT"] == "github-hosted"
    runs << ".build/reports"
  end
  abort "未能唯一定位本轮测试结果" unless runs.size == 1
  abort "测试排队期间参数清单已变更" unless expected == TestArguments.declarations
  modes = mode == "test-all" ? %w[unit ui test asan tsan] : [mode]
  modes.each do |suite|
    path = File.join(runs.first, "#{suite}-cases.json")
    TestArguments.verify(expected, suite, JSON.parse(File.read(path)))
    puts "#{suite} 测试函数及各组实参核对通过"
  end
end
