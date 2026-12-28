export interface IceServerEntry {
  urls: string | string[];
  username?: string;
  credential?: string;
}

export interface IceServersResult {
  iceServers: IceServerEntry[];
  turnEnabled: boolean;
}

export interface TurnPort {
  getIceServers(): Promise<IceServersResult>;
}
