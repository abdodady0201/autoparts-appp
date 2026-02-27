import 'package:dio/dio.dart';

/// AppError — Structured error with user-friendly Arabic messages.
/// Replaces raw exception handling with actionable error types.
class AppError implements Exception {
  final String message;        // Arabic user-facing message
  final AppErrorType type;
  final Map<String, dynamic>? fieldErrors; // Validation errors per field
  final int? statusCode;

  const AppError({
    required this.message,
    required this.type,
    this.fieldErrors,
    this.statusCode,
  });

  /// Parse a DioException into a structured AppError
  factory AppError.fromDioException(DioException e) {
    final response = e.response;
    final data     = response?.data;

    // Network / timeout errors
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return const AppError(
        message: 'انتهت مهلة الاتصال. تحقق من الإنترنت وأعد المحاولة.',
        type: AppErrorType.network,
      );
    }

    if (e.type == DioExceptionType.connectionError) {
      return const AppError(
        message: 'تعذر الاتصال بالخادم. تحقق من اتصال الإنترنت.',
        type: AppErrorType.network,
      );
    }

    if (e.type == DioExceptionType.cancel) {
      return const AppError(message: '', type: AppErrorType.cancelled);
    }

    final statusCode = response?.statusCode ?? 0;
    final serverMsg  = data is Map ? (data['message'] as String?) : null;
    final errors     = data is Map ? (data['errors'] as Map<String, dynamic>?) : null;

    switch (statusCode) {
      case 401:
        return const AppError(
          message: 'انتهت جلسة العمل. الرجاء تسجيل الدخول مجدداً.',
          type: AppErrorType.unauthorized,
          statusCode: 401,
        );
      case 403:
        return AppError(
          message: serverMsg ?? 'غير مصرح لك بهذه العملية.',
          type: AppErrorType.forbidden,
          statusCode: 403,
        );
      case 404:
        return AppError(
          message: serverMsg ?? 'العنصر المطلوب غير موجود.',
          type: AppErrorType.notFound,
          statusCode: 404,
        );
      case 422:
        return AppError(
          message: serverMsg ?? 'بيانات غير صحيحة.',
          type: AppErrorType.validation,
          fieldErrors: errors,
          statusCode: 422,
        );
      case 500:
      case 503:
        return AppError(
          message: serverMsg ?? 'خطأ في الخادم. يرجى المحاولة لاحقاً.',
          type: AppErrorType.server,
          statusCode: statusCode,
        );
      default:
        return AppError(
          message: serverMsg ?? 'حدث خطأ غير متوقع.',
          type: AppErrorType.unknown,
          statusCode: statusCode,
        );
    }
  }

  /// Get first field error message (for form validation display)
  String? fieldError(String field) {
    final errors = fieldErrors?[field];
    if (errors is List && errors.isNotEmpty) return errors.first as String;
    if (errors is String) return errors;
    return null;
  }

  bool get isNetworkError    => type == AppErrorType.network;
  bool get isValidation      => type == AppErrorType.validation;
  bool get isUnauthorized    => type == AppErrorType.unauthorized;
  bool get isCancelled       => type == AppErrorType.cancelled;

  @override
  String toString() => 'AppError($type): $message';
}

enum AppErrorType {
  network,
  unauthorized,
  forbidden,
  notFound,
  validation,
  server,
  cancelled,
  unknown,
}
