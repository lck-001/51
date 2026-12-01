# Pure startup policy tests

These tests use only the C++/Python standard libraries. They do not construct a
Windows/Flutter/COM resource, start the client, or authorize a real validation run.
The N3 header is extracted from the actual production guard; it is not a second
list of accepted names maintained by the test.

From this directory, with Python 3 and a configured C++17 toolchain:

```sh
python -B generate_n3_base_predicate_test.py
out="$(mktemp -d)/new-header"
python -B generate_n3_base_predicate.py --output-dir "$out"
g++ -std=c++17 -I "$out" ../ordinary_ui_policy.cpp ordinary_ui_base_policy_test.cpp -o "$out/n3-policy"
"$out/n3-policy"
```

From a Windows Developer PowerShell with `cl` already configured:

```powershell
python -B generate_n3_base_predicate_test.py
$testRoot = Join-Path $env:TEMP ('n3-base-policy-' + [Guid]::NewGuid().ToString('N'))
python -B generate_n3_base_predicate.py --output-dir $testRoot
cl /nologo /std:c++17 /EHsc /utf-8 "/I$testRoot" ../ordinary_ui_policy.cpp ordinary_ui_base_policy_test.cpp "/Fo$testRoot/" "/Fe$testRoot/n3-policy.exe"
& "$testRoot/n3-policy.exe"
```

Expected current N3 output: `PURE_N3_BASE_CHECKS 15`. The original policy regression
can be compiled separately from `ordinary_ui_policy.cpp` and
`ordinary_ui_policy_test.cpp`; its shared canonical vectors remain unchanged.
The generator accepts only a new explicitly named output directory, rejects a
missing/duplicated guard or extra expression grammar, and never compiles/runs code.
