import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../config.dart';

/// Falha ao falar com um serviço remoto, com uma mensagem pronta para o usuário.
sealed class ApiException implements Exception {
  const ApiException(this.service);

  /// Nome do serviço (ex.: "BioCapture", "Datavalid").
  final String service;

  String get userMessage;

  @override
  String toString() => userMessage;
}

/// Sem conexão, DNS, TLS ou conexão recusada.
class NetworkException extends ApiException {
  const NetworkException(super.service, this.cause);

  final Object cause;

  @override
  String get userMessage => 'Sem conexão com o $service. Verifique a internet e tente novamente.';
}

/// O serviço não respondeu dentro de [AppConfig.requestTimeout].
class RequestTimeoutException extends ApiException {
  const RequestTimeoutException(super.service);

  @override
  String get userMessage => 'O $service demorou demais para responder. Tente novamente.';
}

/// O serviço respondeu com status HTTP de erro.
class HttpStatusException extends ApiException {
  const HttpStatusException(super.service, this.statusCode, this.body);

  final int statusCode;
  final String body;

  /// Detalhe enviado pelo servidor: `detail` (Problem Details), `message` ou o texto bruto.
  String? get detail {
    final text = body.trim();
    if (text.isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        final value = decoded['detail'] ?? decoded['message'] ?? decoded['mensagem'];
        if (value != null) return value.toString();
      }
    } catch (_) {
      // Corpo não é JSON: usa o texto, se for curto o bastante para exibir.
    }
    return text.length <= 200 ? text : null;
  }

  @override
  String get userMessage {
    final reason = switch (statusCode) {
      400 => 'Requisição recusada',
      401 || 403 => 'Acesso não autorizado (chave de API ausente, inválida ou revogada)',
      409 => 'Conflito com um cadastro existente',
      422 => 'Imagem recusada',
      413 => 'Imagem grande demais',
      415 => 'Formato de imagem não suportado',
      429 => 'Limite de requisições atingido; aguarde alguns instantes',
      >= 500 => 'Serviço indisponível no momento',
      _ => 'Falha na requisição',
    };
    final extra = detail;
    return '$service: $reason (HTTP $statusCode)${extra == null ? '' : '\n$extra'}';
  }
}

/// Executa uma chamada HTTP aplicando o timeout padrão e convertendo falhas em [ApiException].
/// Status fora de 2xx também vira [HttpStatusException].
Future<http.Response> guardedRequest(String service, Future<http.Response> Function() request) async {
  final http.Response response;
  try {
    response = await request().timeout(AppConfig.requestTimeout);
  } on TimeoutException {
    throw RequestTimeoutException(service);
  } on SocketException catch (e) {
    throw NetworkException(service, e);
  } on HandshakeException catch (e) {
    throw NetworkException(service, e);
  } on http.ClientException catch (e) {
    throw NetworkException(service, e);
  }
  if (response.statusCode < 200 || response.statusCode >= 300) {
    // Tolerante: um corpo de erro em outra codificação não pode esconder o erro original.
    throw HttpStatusException(service, response.statusCode, utf8.decode(response.bodyBytes, allowMalformed: true));
  }
  return response;
}

/// Mensagem para o usuário a partir de qualquer erro capturado numa tela.
String describeError(Object error) => switch (error) {
  ApiException e => e.userMessage,
  PlatformException e => e.message ?? e.code,
  MissingPluginException _ => 'Recurso indisponível nesta plataforma.',
  _ => 'Erro inesperado: $error',
};
