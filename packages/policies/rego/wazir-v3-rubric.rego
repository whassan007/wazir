package wazir.verifier.v3

default allow = false

allow {
    input.deterministic_passed == true
    input.swebench_passed == true
    input.harness_sandboxed == true
    input.rubric_version == "v3.0"
    count(input.blocking_violations) == 0
}

deny_reasons[msg] {
    not input.deterministic_passed == true
    msg := "deterministic test failed"
}

deny_reasons[msg] {
    not input.swebench_passed == true
    msg := "swebench test failed"
}

deny_reasons[msg] {
    not input.harness_sandboxed == true
    msg := "harness not sandboxed"
}

deny_reasons[msg] {
    not input.rubric_version == "v3.0"
    msg := "rubric version not v3.0"
}

deny_reasons[msg] {
    not count(input.blocking_violations) == 0
    msg := "blocking violations present"
}