/// One supplemental case; imported r2 Lab/ports main never runs on import.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:learning_playback/learning_playback.dart';
import 'coordinator_close_regression.dart' as real;

Future<void> main() async {
  final lab=real.Lab();Object? primary;var cleanup=<String>[];
  String? id;int? revision;var reopened900=false,lateErrorPreserved=false,stackPreserved=false;
  try {
    await lab.init();final version=await lab.createVersion(),baseline=await lab.baseline(version);
    id=version.binding.learningVersionId;revision=baseline.revision+1;
    final marker=StateError('current-session-real-commit-late-return-failure');
    final gate=real.SaveGate(900,afterCommit:true,error:marker);lab.port!.gates.add(gate);
    lab.progress(900);await real.gateReached(gate.entered.future);await real.gateReached(gate.committed.future);
    // The real FileLearningStore already committed900. The owned forwarding
    // return is still held and the same current-session Core remains paused900.
    final committed=await lab.learning!.restoreProgress(id);
    real.check(committed!=null&&committed.position.inMilliseconds==900&&committed.revision==revision,
      'actual-original-Store-commit900-before-close');
    final beforeReads=lab.port!.restores;
    lab.expectCloseError(marker);
    final original=lab.coordinator!.close();
    real.check(lab.coordinator!.current.phase==LearningPlaybackPhase.closed&&
      identical(original,lab.coordinator!.close()),'same-original-close-before-late-error');
    var returned=false;original.whenComplete(()=>returned=true).ignore();
    await Future<void>.delayed(Duration.zero);await Future<void>.delayed(Duration.zero);
    real.check(!returned,'close-must-still-await-original-owned-return');
    gate.unblock();
    Object? caught;StackTrace? caughtStack;
    try {await original;}catch(error,stack){caught=error;caughtStack=stack;}
    real.check(identical(caught,marker),'close-must-fail-original-late-error-not-dedup-heal');
    final errors=lab.coordinator!.closeFailures;
    real.check(errors.length==1&&identical(errors.single.error,marker),'original-error-retained-in-ledger');
    real.check(caughtStack!=null&&errors.single.stackTrace.toString().isNotEmpty&&
      caughtStack.toString()==errors.single.stackTrace.toString(),'original-close-stack-preserved');
    real.check(lab.port!.restores==beforeReads,'no-final-restore-dedup-to-wash-owned-failure');
    real.check(lab.port!.calls.where((c)=>c.position.inMilliseconds==900).length==1,'no900-CAS-retry');
    lateErrorPreserved=true;stackPreserved=true;
  }catch(error){primary=error;}
  finally{cleanup=await lab.finish();}
  if(primary==null&&cleanup.isEmpty&&id!=null) {
    try {
      final checkpoint=await lab.reopen(id);
      real.check(checkpoint!=null&&checkpoint.position.inMilliseconds==900&&checkpoint.revision==revision,
        'fresh-Store-reopen-real900-despite-original-error');
      reopened900=true;
    }catch(error){primary=error;}
  }
  cleanup.addAll(lab.reopenCleanupErrors);
  final passed=primary==null&&cleanup.isEmpty&&lateErrorPreserved&&stackPreserved&&reopened900;
  stdout.writeln(jsonEncode({'schema':'shiyu.real-current-session-owned-save-late-failure-result.v1',
    'case':'current-owned900-realcommit-held-return-close-first-late-error',
    'passed':passed,'failureType':primary?.runtimeType.toString(),'cleanupFailures':cleanup,
    'originalErrorRetained':lateErrorPreserved,'originalStackRetained':stackPreserved,
    'freshRealStoreReopened900':reopened900,'original14EntryExecuted':false,
    'nativeOrAppExecuted':false,'syntheticProfilePreserved':true}));
  if(!passed)exitCode=1;
}
