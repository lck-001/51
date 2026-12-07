/// Plain VM, real File Stores + real Core + real loaded coordinator.
/// Ports change only timing/errors; successful data/reads/CAS remain real.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:learning_core/learning_core.dart';
import 'package:learning_playback/learning_playback.dart';
import 'package:material_core/material_core.dart';
import 'package:playback_core/playback_core.dart';
import 'closing_checkpoint_fixture.dart' as seed;
import 'controlled_playback.dart';

void check(bool value,String label) {if(!value)throw StateError(label);}
Future<void> until(bool Function() predicate,String label) async {
  final end=DateTime.now().add(const Duration(seconds:4));
  while(!predicate()) {
    if(DateTime.now().isAfter(end))throw StateError(label);
    await Future<void>.delayed(const Duration(milliseconds:1));
  }
}
Future<Object> failure(Future<void> work) async {
  try {await work;}catch(error){return error;}
  throw StateError('expected-original-failure');
}
Future<void> gateReached(Future<void> work)=>work.timeout(const Duration(seconds:5));

final class SaveGate {
  SaveGate(this.positionMs,{this.afterCommit=false,this.error,this.beforeRealCommit});
  final int positionMs;
  final bool afterCommit;
  final Object? error;
  final Future<void> Function(SaveCall)? beforeRealCommit;
  final entered=Completer<void>(),committed=Completer<void>(),release=Completer<void>();
  bool used=false;
  void unblock(){if(!release.isCompleted)release.complete();}
}
final class SaveCall {
  SaveCall(this.session,this.expectedRevision,this.sentenceId,this.position);
  final LearningPlaybackSession session;
  final int expectedRevision;
  final String sentenceId;
  final Duration position;
}
final class LearningPort implements LearningStore {
  LearningPort(this.real);
  final FileLearningStore real;
  final gates=<SaveGate>[];
  final calls=<SaveCall>[];
  final realSaveErrors=<Object>[];
  Object? nextRestoreError;
  int restores=0;
  @override String get trustedOwnerId=>real.trustedOwnerId;
  @override LearningRecoveryReport get recoveryReport=>real.recoveryReport;
  @override Future<LearningVersion> createVersion({required String materialVersionId,
    required Iterable<LearningSentenceInput> sentences,required ContentProvenance textProvenance,
    LearningMediaInput? media})=>real.createVersion(materialVersionId:materialVersionId,
      sentences:sentences,textProvenance:textProvenance,media:media);
  @override Future<LearningVersion> readVersion(String id)=>real.readVersion(id);
  @override Future<List<LearningVersion>> listVersions({String? materialId})=>real.listVersions(materialId:materialId);
  @override Future<LearningPlaybackSession> openPlayback(String id)=>real.openPlayback(id);
  @override Future<ArtifactRef> mediaArtifactFor(PlaybackItem item)=>real.mediaArtifactFor(item);
  @override Future<ProgressCheckpoint?> restoreProgress(String id) async {
    restores++;
    final error=nextRestoreError;nextRestoreError=null;
    if(error!=null)throw error;
    return real.restoreProgress(id);
  }
  @override Future<ProgressCheckpoint> saveProgress({required LearningPlaybackSession session,
    required int expectedRevision,required String sentenceId,required Duration position}) async {
    final call=SaveCall(session,expectedRevision,sentenceId,position);calls.add(call);
    SaveGate? gate;
    for(final candidate in gates) {
      if(!candidate.used&&candidate.positionMs==position.inMilliseconds) {gate=candidate;candidate.used=true;break;}
    }
    if(gate!=null) {
      gate.entered.complete();
      if(!gate.afterCommit) {
        await gate.release.future;
        if(gate.error!=null)throw gate.error!;
      }
      await gate.beforeRealCommit?.call(call);
    }
    ProgressCheckpoint result;
    try {
      result=await real.saveProgress(session:session,expectedRevision:expectedRevision,
        sentenceId:sentenceId,position:position);
    }catch(error){realSaveErrors.add(error);rethrow;}
    if(gate!=null) {
      gate.committed.complete();
      if(gate.afterCommit) {await gate.release.future;if(gate.error!=null)throw gate.error!;}
    }
    return result;
  }
  @override Future<void> close()=>real.close();
}

/// Only cancellation outcome is injectable, after the real subscription cancel.
final class PlaybackPort implements Playback {
  PlaybackPort(this.real);
  final PlaybackController real;
  Object? cancelError;
  bool realSubscriptionCancelled=false;
  @override PlaybackSnapshot get current=>real.current;
  @override Future<CommandResult> dispatch(PlaybackCommand command)=>real.dispatch(command);
  @override Stream<PlaybackSnapshot> get snapshots=>_CancelStream(real.snapshots,this);
}
final class _CancelStream extends Stream<PlaybackSnapshot> {
  _CancelStream(this.real,this.port);
  final Stream<PlaybackSnapshot> real;final PlaybackPort port;
  @override StreamSubscription<PlaybackSnapshot> listen(void Function(PlaybackSnapshot)? onData,
    {Function? onError,void Function()? onDone,bool? cancelOnError})=>_CancelSubscription(
      real.listen(onData,onError:onError,onDone:onDone,cancelOnError:cancelOnError),port);
}
final class _CancelSubscription implements StreamSubscription<PlaybackSnapshot> {
  _CancelSubscription(this.real,this.port);
  final StreamSubscription<PlaybackSnapshot> real;final PlaybackPort port;
  @override Future<void> cancel() async {await real.cancel();port.realSubscriptionCancelled=true;
    final error=port.cancelError;if(error!=null)throw error;}
  @override void onData(void Function(PlaybackSnapshot)? fn)=>real.onData(fn);
  @override void onError(Function? fn)=>real.onError(fn);
  @override void onDone(void Function()? fn)=>real.onDone(fn);
  @override void pause([Future<void>? resumeSignal])=>real.pause(resumeSignal);
  @override void resume()=>real.resume();
  @override bool get isPaused=>real.isPaused;
  @override Future<E> asFuture<E>([E? futureValue])=>real.asFuture<E>(futureValue);
}

final class Lab {
  late Directory root;
  FileMaterialStore? materials;
  FileLearningStore? learning;
  LearningPort? port;
  final engine=ControlledEngine(),system=ControlledSystem();
  PlaybackController? core;
  PlaybackPort? playback;
  FilePlayableCache? cache;
  LearningPlaybackCoordinator? coordinator;
  StreamSubscription<LearningPlaybackSnapshot>? observer;
  Object? expectedCoordinatorCleanupError;
  final reopenCleanupErrors=<String>[];
  final evidence=<String,Object?>{};
  Future<void> init() async {
    root=await Directory.systemTemp.createTemp('coor-target-');
    materials=await FileMaterialStore.open(root:Directory('${root.path}/materials'),trustedOwnerId:'synthetic-targeted-close-owner');
    learning=await FileLearningStore.open(root:Directory('${root.path}/learning'),materials:materials!);
    port=LearningPort(learning!);core=PlaybackController(engine:engine,system:system);
    playback=PlaybackPort(core!);
    cache=FilePlayableCache(root:Directory('${root.path}/playable'),materials:materials!,learning:port!);
    coordinator=LearningPlaybackCoordinator(learning:port!,playback:playback!,mediaCache:cache!);
  }
  Future<LearningVersion> createVersion() async {
    final draft=await materials!.createDraft(title:'Synthetic target',text:'自造关闭验证。');
    final source=await materials!.confirmVersion(materialId:draft.materialId,expectedRevision:draft.revision);
    final artifact=await materials!.importArtifact(seed.silence());
    const provenance=ContentProvenance(origin:ContentOrigin.synthetic,reference:'fixture:targeted-close-no-ai');
    return learning!.createVersion(materialVersionId:source.versionId,
      sentences:[const LearningSentenceInput(english:'Synthetic close checkpoint.',translation:'自造关闭验证。')],
      textProvenance:provenance,media:LearningMediaInput(artifact:artifact,provenance:provenance,
        timings:[const SentenceTiming(sentenceIndex:0,startMs:0,endMs:6000)]));
  }
  Future<void> open(LearningVersion v) async {
    final before=engine.count('open');
    final work=coordinator!.open(v.binding.learningVersionId,restorePosition:false);
    await until(()=>engine.count('open')>before,'real-open-required');
    final token=engine.last('open').token;
    engine.emit(EngineStateChanged(token,PlaybackActual.paused));
    engine.emit(EngineProgress(token,position:Duration.zero,duration:const Duration(seconds:6)));
    final result=await work;
    check(result.status==LearningOpenStatus.ready,'loaded-coordinator-ready');
  }
  void progress(int ms)=>engine.emit(EngineProgress(core!.current.token,
    position:Duration(milliseconds:ms),duration:const Duration(seconds:6)));
  Future<ProgressCheckpoint> baseline(LearningVersion v) async {
    await open(v);progress(200);await coordinator!.flushProgress();
    final cp=(await learning!.restoreProgress(v.binding.learningVersionId))!;
    check(cp.position.inMilliseconds==200,'real-baseline-200');return cp;
  }
  Future<List<String>> finish() async {
    final errors=<String>[];
    for(final gate in port?.gates??<SaveGate>[])gate.unblock();
    Future<void> close(String name,Future<void> Function() fn,{Object? expected}) async {
      try {await fn();}
      catch(error) {if(expected==null||!identical(error,expected))errors.add('$name:${error.runtimeType}');}
    }
    if(coordinator!=null)await close('coordinator',coordinator!.close,expected:expectedCoordinatorCleanupError);
    await close('formal-subscription',()async{await observer?.cancel();});
    if(cache!=null)await close('cache',()async{cache!.retire();await cache!.drain();});
    if(core!=null)await close('core',core!.dispose);
    await close('engine-stream',engine.source.close);
    await close('system-stream',system.source.close);
    if(learning!=null)await close('learning',learning!.close);
    if(materials!=null)await close('materials',materials!.close);
    return errors; // Fresh synthetic files remain; no deletion or profile reuse.
  }
  Future<ProgressCheckpoint?> reopen(String id) async {
    FileMaterialStore? m;FileLearningStore? l;
    ProgressCheckpoint? result;AsyncError? primary;
    try {
      m=await FileMaterialStore.open(root:Directory('${root.path}/materials'),trustedOwnerId:'synthetic-targeted-close-owner');
      l=await FileLearningStore.open(root:Directory('${root.path}/learning'),materials:m);
      result=await l.restoreProgress(id);
    }catch(error,stack){primary=AsyncError(error,stack);}
    finally {
      try{await l?.close();}catch(error){reopenCleanupErrors.add('reopened-learning:${error.runtimeType}');}
      try{await m?.close();}catch(error){reopenCleanupErrors.add('reopened-materials:${error.runtimeType}');}
    }
    if(primary!=null)Error.throwWithStackTrace(primary.error,primary.stackTrace);
    if(reopenCleanupErrors.isNotEmpty)throw StateError('reopened-resource-cleanup-failed');
    return result;
  }
  void expectCloseError(Object error){expectedCoordinatorCleanupError=error;}
}

Future<void> main() async {
  var passed=0,failed=0;
  Future<void> run(String name,Future<List<String>> Function(Lab) body) async {
    final lab=Lab();Object? primary;var cleanup=<String>[];var ids=<String>[];
    try {await lab.init();ids=await body(lab);}
    catch(error){primary=error;}
    finally{cleanup=await lab.finish();}
    if(primary==null&&cleanup.isEmpty) {
      try {for(final id in ids) {
        final cp=await lab.reopen(id);
        final expected=lab.evidence['reopen:$id']as Map<String,int>;
        check(cp!=null&&cp.position.inMilliseconds==expected['ms']&&cp.revision==expected['revision'],
          'fresh-real-Store-reopen-must-match');
      }}catch(error){primary=error;}
    }
    cleanup.addAll(lab.reopenCleanupErrors);
    final ok=primary==null&&cleanup.isEmpty;
    if(ok)passed++;else failed++;
    stdout.writeln(jsonEncode({'case':name,'passed':ok,'failureType':primary?.runtimeType.toString(),
      'cleanupFailures':cleanup,'nativeMediaExecuted':false,'realStoresReopened':ok&&ids.isNotEmpty}));
  }
  void expectReopen(Lab l,LearningVersion v,int ms,int revision) {
    l.evidence['reopen:${v.binding.learningVersionId}']={'ms':ms,'revision':revision};
  }
  await run('queued900-same-turn-close-persists-real900',(l)async{
    final v=await l.createVersion(),base=await l.baseline(v);
    l.progress(900);await l.coordinator!.close();
    expectReopen(l,v,900,base.revision+1);return[v.binding.learningVersionId];
  });
  for(final after in [false,true]) {
    await run('inflight900-${after?'after':'before'}-commit-close-waits-deduplicates',(l)async{
      final v=await l.createVersion(),base=await l.baseline(v);
      final gate=SaveGate(900,afterCommit:after);l.port!.gates.add(gate);
      l.progress(900);await gateReached(gate.entered.future);
      if(after)await gateReached(gate.committed.future);
      final work=l.coordinator!.close();var returned=false;
      work.whenComplete(()=>returned=true).ignore();await settle(3);
      check(!returned,'close-must-wait-for-real-owned-save-return');gate.unblock();await work;
      check(l.port!.calls.where((c)=>c.position.inMilliseconds==900).length==1,'no-duplicate-900-writer');
      expectReopen(l,v,900,base.revision+1);return[v.binding.learningVersionId];
    });
  }
  await run('captured900-then-real-CoreStop-epoch-reset-cannot-overwrite',(l)async{
    final v=await l.createVersion(),base=await l.baseline(v);l.progress(900);
    final before=l.core!.current.token.commandEpoch,work=l.coordinator!.close();
    final stopped=await l.core!.dispatch(const Stop());
    l.engine.emit(EngineStateChanged(stopped.token,PlaybackActual.idle));l.progress(0);
    check(l.core!.current.token.commandEpoch>before&&l.core!.current.position==Duration.zero,'real-stop-reset');
    await work;expectReopen(l,v,900,base.revision+1);return[v.binding.learningVersionId];
  });
  await run('samepoint-dedup-keeps-real-revision',(l)async{
    final v=await l.createVersion(),base=await l.baseline(v),calls=l.port!.calls.length;
    await l.coordinator!.close();check(l.port!.calls.length==calls,'samepoint-must-not-save');
    expectReopen(l,v,200,base.revision);return[v.binding.learningVersionId];
  });
  for(final pending in [true,false]) {
    await run(pending?'pendingSeek-ineligible-no-new-checkpoint':'protectedStop-ineligible-no-zero-checkpoint',(l)async{
      final v=await l.createVersion(),base=await l.baseline(v);
      if(pending) {
        await l.coordinator!.dispatch(const Seek(Duration(milliseconds:900)));
        check(l.core!.current.pendingSeek!=null,'real-pending-seek-required');
      }else {
        final stopped=await l.coordinator!.dispatch(const Stop());
        l.engine.emit(EngineStateChanged(stopped.token,PlaybackActual.idle));l.progress(0);
      }
      await l.coordinator!.close();expectReopen(l,v,200,base.revision);return[v.binding.learningVersionId];
    });
  }
  await run('close-twice-and-sync-closed-listener-share-original-future',(l)async{
    final v=await l.createVersion(),base=await l.baseline(v);l.progress(900);
    Future<void>? reentrant;
    l.observer=l.coordinator!.snapshots.listen((s){if(s.phase==LearningPlaybackPhase.closed)reentrant=l.coordinator!.close();});
    final first=l.coordinator!.close();
    check(reentrant!=null&&identical(first,reentrant)&&identical(first,l.coordinator!.close()),'one-original-close-future');
    await first;expectReopen(l,v,900,base.revision+1);return[v.binding.learningVersionId];
  });
  for(final restore in [false,true]) {
    await run(restore?'closing-real-read-port-failure-preserves-original':'closing-write-port-failure-preserves-original-no-retry',(l)async{
      final v=await l.createVersion(),base=await l.baseline(v),marker=StateError(restore?'restore-fault':'save-fault');
      if(restore)l.port!.nextRestoreError=marker;
      else {final gate=SaveGate(900,error:marker);gate.unblock();l.port!.gates.add(gate);}
      l.progress(900);l.expectCloseError(marker);
      final first=l.coordinator!.close();check(identical(await failure(first),marker),'original-error-identity');
      check(identical(first,l.coordinator!.close()),'failed-close-no-retry');
      check(l.port!.calls.where((c)=>c.position.inMilliseconds==900).length==(restore?0:1),'exact-failed-write-attempts');
      expectReopen(l,v,200,base.revision);return[v.binding.learningVersionId];
    });
  }
  await run('real-CAS-conflict-preserved-no-retry',(l)async{
    final v=await l.createVersion(),base=await l.baseline(v);
    final gate=SaveGate(900,beforeRealCommit:(call)async{
      await l.learning!.saveProgress(session:call.session,expectedRevision:call.expectedRevision,
        sentenceId:call.sentenceId,position:const Duration(milliseconds:700));
    });gate.unblock();l.port!.gates.add(gate);l.progress(900);
    final error=await failure(l.coordinator!.close());
    check(l.port!.realSaveErrors.length==1&&identical(error,l.port!.realSaveErrors.single)&&
      error is LearningStoreException&&error.code==LearningErrorCode.revisionConflict,'real-store-CAS-error');
    l.expectCloseError(error);check(l.port!.calls.where((c)=>c.position.inMilliseconds==900).length==1,'no-CAS-retry');
    expectReopen(l,v,700,base.revision+1);return[v.binding.learningVersionId];
  });
  await run('oldsession-owned-save-late-fail-sticky-after-newsession-success',(l)async{
    final old=await l.createVersion(),base=await l.baseline(old),next=await l.createVersion();
    final marker=StateError('old-owned-late-failure'),gate=SaveGate(900,afterCommit:true,error:marker);l.port!.gates.add(gate);
    l.progress(900);await gateReached(gate.entered.future);await gateReached(gate.committed.future);
    await l.open(next);gate.unblock();await settle();
    l.progress(300);await l.coordinator!.flushProgress();
    check(l.coordinator!.current.error==null&&l.coordinator!.current.phase==LearningPlaybackPhase.ready,
      'old-failure-must-not-pollute-new-live-UI');
    final nextCP=(await l.learning!.restoreProgress(next.binding.learningVersionId))!;
    check(nextCP.position.inMilliseconds==300,'newsession-real-success-after-old-fail');
    l.expectCloseError(marker);check(identical(await failure(l.coordinator!.close()),marker),'old-owned-error-must-remain');
    expectReopen(l,old,900,base.revision+1);expectReopen(l,next,300,nextCP.revision);
    return[old.binding.learningVersionId,next.binding.learningVersionId];
  });
  await run('superseded-queued-before-Store-call-skips-without-writer-failure',(l)async{
    final old=await l.createVersion(),base=await l.baseline(old),next=await l.createVersion();
    l.progress(900);await l.open(next);await settle();
    check(l.port!.calls.where((c)=>c.position.inMilliseconds==900).isEmpty,'superseded-not-an-owned-physical-write');
    l.progress(300);await l.coordinator!.flushProgress();final cp=(await l.learning!.restoreProgress(next.binding.learningVersionId))!;
    await l.coordinator!.close();check(l.coordinator!.closeFailures.isEmpty,'no-fabricated-writer-failure');
    expectReopen(l,old,200,base.revision);expectReopen(l,next,300,cp.revision);
    return[old.binding.learningVersionId,next.binding.learningVersionId];
  });
  await run('two-original-failures-ledger-order-and-getter-immutable',(l)async{
    final v=await l.createVersion(),base=await l.baseline(v);
    final writeError=StateError('owned-write-failure'),cancelError=StateError('after-real-subscription-cancel-failure');
    final gate=SaveGate(900,error:writeError);l.port!.gates.add(gate);l.progress(900);
    await gateReached(gate.entered.future);gate.unblock();
    await until(()=>l.coordinator!.current.error=='checkpoint_failed','owned-failure-observed');
    l.playback!.cancelError=cancelError;l.expectCloseError(writeError);
    check(identical(await failure(l.coordinator!.close()),writeError),'first-original-error-rethrown');
    final ledger=l.coordinator!.closeFailures;
    check(l.playback!.realSubscriptionCancelled&&ledger.length==2&&
      identical(ledger[0].error,writeError)&&identical(ledger[1].error,cancelError),'ordered-original-multi-error-ledger');
    var immutable=false;
    try{ledger.add(AsyncError(StateError('not-added'),StackTrace.current));}on UnsupportedError{immutable=true;}
    check(immutable&&l.coordinator!.closeFailures.length==2,'immutable-diagnostic-ledger');
    expectReopen(l,v,200,base.revision);return[v.binding.learningVersionId];
  });
  stdout.writeln(jsonEncode({'schema':'shiyu.real-coordinator-close-targeted-results.v1','passed':passed,'failed':failed,
    'expectedCases':14,'realStoreCoreLoadedCoordinator':true,'nativeOrAppExecuted':false,
    'originalFailedProfilesRead':false,'syntheticProfilesPreserved':true}));
  if(failed!=0||passed!=14)exitCode=1;
}
