# frozen_string_literal: true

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
TestArguments.declarations
puts "测试实参清单及漏跑、重复和错值样本核对通过"
