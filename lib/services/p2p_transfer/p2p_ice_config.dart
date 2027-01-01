// Strictly STUN only config for direct file transfers.
// Keep isolated so future voice and video call configs can manage TURN independently.
const List<String> kFileTransferStunServers = <String>[
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
];

const int kFileTransferChunkSize = 65536;
const int kFileTransferChunkSizeFallback = 16384;
const int kFileTransferLowBufferThreshold = 524288;
const int kFileTransferMaxBufferedBytes = 4194304;
const int kFileTransferIceGatheringTimeoutSeconds = 8;
const bool kFileTransferOrdered = true;

Map<String, dynamic> buildFileTransferIceConfig() {
  return <String, dynamic>{
    'iceServers': <Map<String, dynamic>>[
      <String, dynamic>{'urls': kFileTransferStunServers},
    ],
    'sdpSemantics': 'unified-plan',
    'iceCandidatePoolSize': 0,
  };
}
