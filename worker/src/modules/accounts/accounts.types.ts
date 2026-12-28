export interface AccountRecord {
  id: string;
  account_name: string | null;
  email: string | null;
  recovery_email: string | null;
  recovery_email_verified: number;
  dob: string | null;
  data_reset_scheduled_at: number | null;
  deletion_scheduled_at: number | null;
  created_at: number;
}

export interface AccountSessionRow {
  id: number;
  installation_id: string;
  status: string;
  jti: string | null;
  created_at: number;
  last_seen_at: number;
}

export interface AccountProfileRow {
  id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
  banner_url: string | null;
  profile_number: number;
  profile_type: string;
  is_private: number;
  deactivated_at: number | null;
  deletion_scheduled_at: number | null;
  created_at: number;
  is_mounted: number;
}
