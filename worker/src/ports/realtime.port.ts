export interface RealtimeBroadcastResult {
  ok: boolean;
  delivered: number;
}

export interface RealtimePort {
  broadcastToRoom(roomName: string, events: unknown[]): Promise<RealtimeBroadcastResult>;
  disconnectDevice(roomName: string, userId: string, deviceId: number): Promise<void>;
  notifyInboxes<TEvent>(
    userIds: string[],
    buildEvents: (userId: string) => TEvent[],
  ): Promise<Set<string>>;
}
