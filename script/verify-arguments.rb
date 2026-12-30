# frozen_string_literal: true

require "tmpdir"
require_relative "test-arguments"

def sample(key, names)
  {
    "nodeType" => "Test Case", "nodeIdentifier" => "#{key}(_:)",
    "children" => names.map { |name| { "nodeType" => "Arguments", "name" => name } }
  }
end

def must_reject(reason)
  yield
  abort "错误放行了#{reason}"
rescue RuntimeError => error
  raise unless error.message.include?(reason)
end

# 期望值独立于结果树，允许乱序。总数相同也不能把缺少的一组用其他组补齐。
model = "BrowserTests/volume"
view = "ViewerTests/image"
expected = { model => %w[false nil true], view => ['"图片"', '"视频"'] }
unit = sample(model, %w[true false nil])
ui = sample(view, ['"视频"', '"图片"'])
TestArguments.verify(expected, "unit", "testNodes" => [unit])
playback = "ViewerTests/profileChapterPlayback"
special = expected.merge(playback => [])
TestArguments::PROFILES.each do |mode|
  TestArguments.verify(special, mode, "testNodes" => [sample(playback, [])])
  must_reject("参数不符") { TestArguments.verify(special, mode, "testNodes" => [ui]) }
end
must_reject("参数不符") { TestArguments.verify(special, "test", "testNodes" => [sample(playback, [])]) }
TestArguments.verify(expected, "ui", "testNodes" => [ui])
TestArguments.verify(expected, "test", "testNodes" => [{ "children" => [unit, ui] }])
[[], %w[true nil], %w[true true nil], %w[true nil false false], %w[true nil 0]].each do |names|
  must_reject("参数不符") do
    TestArguments.verify(expected, "test", "testNodes" => [sample(model, names), ui])
  end
end
must_reject("参数不符") { TestArguments.verify(expected, "test", "testNodes" => [unit]) }
must_reject("测试执行重复") { TestArguments.verify(expected, "ui", "testNodes" => [ui, ui]) }
must_reject("尚不支持") { TestArguments.values("dynamicValue") }
abort "类型标识解析失败" unless TestArguments.values("UTType.heic, .tiff") == %w[public.heic public.tiff]
# 汇总不同模式的缺失报告、错误参数和单组失败，不能因第一处不符而中断。
Dir.mktmpdir("arguments-") do |dir|
  failed = sample(model, %w[nil true])
  failed["children"].first["result"] = "Failed"
  reports = {
    "unit" => [failed], "ui" => [ui], "test" => [sample(model, []), sample(view, [])],
    "tsan" => [sample(model, %w[true true nil]), ui]
  }
  reports.each do |mode, nodes|
    File.write(File.join(dir, "#{mode}-cases.json"), JSON.generate("testNodes" => nodes))
  end
  errors = TestArguments.verify_runs(expected, "test-all", dir).join("\n")
  ["unit #{model} nil 结果为 Failed", "unit #{model} 参数不符", "test #{model} 参数不符",
   "test #{view} 参数不符", "asan 未取得", "tsan #{model} 参数不符", "ubsan 未取得", "malloc 未取得"].each do |message|
    abort "没有汇总 #{message}" unless errors.include?(message)
  end
  abort "误报通过的界面测试" if errors.include?("ui 核对失败")
  stale = TestArguments.verify_runs(expected, "ui", dir, started: [])
  abort "错误采信历史报告" unless stale.first.to_s.include?("未取得")
end
TestArguments.declarations
puts "测试实参清单及漏跑、重复和错值样本核对通过"
