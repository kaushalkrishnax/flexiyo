UPDATE user_profiles
SET username = LOWER(username)
WHERE username != LOWER(username);
