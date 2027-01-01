// Base class for all Flexiyo application exceptions.
class FlexiyoException implements Exception {
  const FlexiyoException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'FlexiyoException($statusCode): $message';
}

// Thrown when an HTTP request fails (non 2xx response).
class ApiException extends FlexiyoException {
  const ApiException(super.message, {super.statusCode});
}

class SessionLimitException extends ApiException {
  const SessionLimitException(
    super.message, {
    required this.sessions,
  }) : super(statusCode: 409);

  final List<Map<String, dynamic>> sessions;
}

// Thrown when the user is not authenticated or JWT has expired.
class UnauthorizedException extends FlexiyoException {
  const UnauthorizedException([super.message = 'Unauthorized'])
      : super(statusCode: 401);
}

// Thrown when a requested resource is not found.
class NotFoundException extends FlexiyoException {
  const NotFoundException([super.message = 'Not found'])
      : super(statusCode: 404);
}

// Thrown when network connectivity is unavailable.
class NetworkException extends FlexiyoException {
  const NetworkException([super.message = 'Network error']) : super();
}

// Thrown when encryption or key operations fail.
class CryptoException extends FlexiyoException {
  const CryptoException(super.message);
}

// Thrown when local database operations fail.
class StorageException extends FlexiyoException {
  const StorageException(super.message);
}

// Thrown when message decryption fails
class DecryptionException extends CryptoException {
  const DecryptionException(super.message);
}

// Thrown when rate limiting is enforced by the server
class RateLimitException extends FlexiyoException {
  const RateLimitException(super.message, {required this.retryAfterMs})
      : super(statusCode: 429);

  final int retryAfterMs;
}

// Thrown when the user is required to verify their email before proceeding.
class EmailVerificationRequiredException extends FlexiyoException {
  const EmailVerificationRequiredException([
    super.message = 'Verify your email to use this feature.',
  ]) : super(statusCode: 403);
}
