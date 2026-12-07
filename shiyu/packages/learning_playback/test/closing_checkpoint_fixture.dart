// Original synthetic PCM silence; no recording, TTS or native playback.
import 'dart:typed_data';

Uint8List silence() {
  final bytes=Uint8List(44+6*8000*2), d=ByteData(44+6*8000*2);
  void tag(int p,String s)=>bytes.setRange(p,p+s.length,s.codeUnits);
  tag(0,'RIFF');tag(8,'WAVE');tag(12,'fmt ');tag(36,'data');
  d.setUint32(4,bytes.length-8,Endian.little);d.setUint32(16,16,Endian.little);
  d.setUint16(20,1,Endian.little);d.setUint16(22,1,Endian.little);
  d.setUint32(24,8000,Endian.little);d.setUint32(28,16000,Endian.little);
  d.setUint16(32,2,Endian.little);d.setUint16(34,16,Endian.little);
  d.setUint32(40,bytes.length-44,Endian.little);
  for(final span in [(4,8),(16,36),(40,44)]) {
    bytes.setRange(span.$1,span.$2,d.buffer.asUint8List(),span.$1);
  }
  return bytes; // Original synthetic PCM silence, no TTS or audio device.
}
