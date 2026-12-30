# Xcode 把命令行主动排除的测试也列为 disabled。全量和消毒器检查不允许排除任何用例。
def in_scope:
    if ($mode | startswith("profile-")) then . == ($bundle + "/ViewerTests/profileChapterPlayback()")
    elif $mode == "unit" then startswith($bundle + "/ViewerTests/") | not
    elif $mode == "ui" then startswith($bundle + "/ViewerTests/")
    else true end;

$plan[0] as $inventory |
$summary[0] as $run |
$results[0] as $tree |
([$inventory.values[].enabledTests[].identifier] | sort) as $expected |
[$tree | .. | objects | select(.nodeType == "Test Case")] as $cases |
($cases | map($bundle + "/" + .nodeIdentifier) | sort) as $actual |
# 总摘要按测试函数计数，设备摘要按实际执行次数计数，包含参数化用例的每组参数。
($cases | map([.children[]? | select(.nodeType == "Arguments")] | length | [1, .] | max) | add) as $executions |
([$run.devicesAndConfigurations[].passedTests] | add) as $passed |
if ($inventory.errors | length) > 0 or ($expected | length) == 0 then
    error("Xcode 测试清单为空或生成失败")
elif any($inventory.values[].disabledTests[].identifier; in_scope) or any($expected[]; in_scope | not) then
    error("测试筛选范围异常，或范围内有禁用的用例")
elif $expected != $actual then
    error("测试清单不匹配，缺少 \($expected - $actual)，额外 \($actual - $expected)")
elif $executions != $passed then
    error("测试及参数结果共 \($executions) 次，与设备摘要通过的 \($passed) 次不符")
elif $run.result != "Passed" or $run.failedTests != 0 or $run.skippedTests != 0 or
    $run.passedTests != ($expected | length) or $run.totalTestCount != $run.passedTests or
    any($tree | .. | objects | select(.nodeType == "Test Case" or .nodeType == "Arguments"); .result != "Passed")
then
    error("测试未完整通过，请检查本轮的 xcresult")
else
    $run | {passedTests, failedTests, skippedTests, totalTestCount, executions: $executions,
            runtimeWarnings: (.runtimeWarnings | length)}
end
