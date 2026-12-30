export interface EncryptedPepperResult {
  perUserPepperEnc: string;
  serverKekVersion: number;
}

export interface PepperCipherPort {
  isConfigured(): boolean;
  getCurrentVersion(): number;
  encryptPepper(userId: string, pepperBytes: Uint8Array): Promise<EncryptedPepperResult>;
  decryptPepper(
    userId: string,
    perUserPepperEnc: string,
    kekVersion: number,
  ): Promise<Uint8Array>;
}
