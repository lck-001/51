// Pure C++ policy only: no Windows/Flutter/COM headers or resource APIs.
// The generated header is extracted from the actual startup guard expression;
// the test does not copy a separately maintained list into its predicate.
#include "../ordinary_ui_policy.h"
#include "n3_base_predicate.generated.h"
#include <iostream>
#include <stdexcept>

int main() {
  int checks = 0;
  auto check = [&](bool value) { if (!value) throw std::runtime_error("pure-base-policy"); ++checks; };
  check(ActualValidationBaseLeaf(L".ui-runs"));
  check(ActualValidationBaseLeaf(L".ui-runs-n3"));
  check(ActualValidationBaseLeaf(L".ui-runs-n3b"));
  check(ActualValidationBaseLeaf(L".ui-runs-n3c"));
  check(ActualValidationBaseLeaf(L".ui-runs-n3d"));
  check(ActualValidationBaseLeaf(L".ui-runs-n3e"));
  check(ActualValidationBaseLeaf(L".ui-runs-n3f"));
  check(ActualValidationBaseLeaf(L".ui-runs-n3g"));
  check(ActualValidationBaseLeaf(L".ui-runs-n3h"));
  for (const auto& leaf : {L".ui-runs-x", L".ui-runs-n30", L".ui-runs-n3-extra", L".ui-runs-n3b-extra", L".ui-runs-n3c-extra", L".ui-runs-n3d-extra", L".ui-runs-n3e-extra", L".ui-runs-n3f-extra", L".ui-runs-n3g-extra", L".ui-runs-n3h-extra", L".ui-runs-n3i", L".UI-RUNS-N3", L"profile", L""}) {
    check(!ActualValidationBaseLeaf(leaf));
  }
  const std::vector<std::wstring> args = {L"--shiyu-ui-validation=ordinary-empty-ui", L"--shiyu-ui-run=ui-1234abcd",
      L"--shiyu-ui-attempt=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", L"--shiyu-ui-desktop=ShiyuIso_cccccccccccccccccccccccccccccccc", L"--shiyu-ui-silent=true"};
  using namespace shiyu_ui;
  const auto accepted = ParseOptions(args,true,true,true);
  check(accepted.mode == Mode::validation);
  for (auto decision : {ParseOptions(args,true,true,false), ParseOptions(args,true,false,true), ParseOptions(args,false,true,true)}) {
    int resources = 0;
    check(AfterGuard(decision,[&](Mode) { ++resources; return 0; }) == 64 && resources == 0);
  }
  check(DesktopEvidence(accepted,"WinSta0",accepted.desktop,"Default",0x20087));
  check(!DesktopEvidence(accepted,"WinSta0","Default","Default",0x20087));
  check(!DesktopEvidence(accepted,"WinSta0",accepted.desktop,accepted.desktop,0x20087));
  std::cout << "PURE_N3_BASE_CHECKS " << checks << '\n';
  return 0;
}
