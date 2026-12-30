package com.banking.iam.common;

import com.banking.iam.verification.InvalidVerificationTokenException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.*;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.validation.FieldError;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.context.request.ServletWebRequest;
import org.springframework.web.context.request.WebRequest;
import org.springframework.web.servlet.mvc.method.annotation.ResponseEntityExceptionHandler;
import tools.jackson.databind.DatabindException;

import java.net.URI;
import java.util.*;
import java.util.stream.Collectors;

@RestControllerAdvice
public class ApiExceptionHandler extends ResponseEntityExceptionHandler {
    private static final Logger log = LoggerFactory.getLogger(ApiExceptionHandler.class);

    record FieldProblem(String field, String message) {
    }

    @Override
    protected ResponseEntity<Object> handleMethodArgumentNotValid(
            MethodArgumentNotValidException ex, HttpHeaders headers,
            HttpStatusCode status, WebRequest request) {
        Map<String, String> errorMap = ex.getFieldErrors().stream()
                .sorted(Comparator.comparing(FieldError::getDefaultMessage))
                .collect(Collectors.toMap(
                        e -> toSnakeCase(e.getField()),
                        FieldError::getDefaultMessage,
                        (a, b) -> a + "; " + b,
                        TreeMap::new));
        List<FieldProblem> errors = errorMap.entrySet().stream()
                .map(entry -> new FieldProblem(entry.getKey(), entry.getValue())).toList();
        String detail = errors.size() == 1 ? "1 field is invalid." : errors.size() + " fields are invalid.";
        return badRequest(detail, errors, headers, request);

    }

    @Override
    protected ResponseEntity<Object> handleHttpMessageNotReadable(
            HttpMessageNotReadableException ex, HttpHeaders headers,
            HttpStatusCode status, WebRequest request) {
        if (ex.getCause() instanceof DatabindException cause) {
            String field = cause.getPath().stream().map(reference ->
                            reference.getPropertyName()).filter(Objects::nonNull)
                    .collect(Collectors.joining("."));
            if (!field.isEmpty()) {
                return badRequest("1 field is invalid.",
                        List.of(new FieldProblem(field, "has the wrong type or format")),
                        headers, request);
            }

        }
        return badRequest("The request body is missing or is not valid JSON.",
                List.of(), headers, request);
    }

    @ExceptionHandler(InvalidVerificationTokenException.class)
    protected ResponseEntity<Object> handleInvalidVerificationTokenException(InvalidVerificationTokenException exception, WebRequest request) {
        return invalidVerificationLink(request, exception.getReason());
    }

    private ResponseEntity<Object> badRequest(String detail, List<FieldProblem> errors, HttpHeaders headers, WebRequest request) {
        ProblemDetail problemDetail = problem(HttpStatus.BAD_REQUEST, detail,
                "/problems/validation-error", "Request validation failed", request);
        problemDetail.setProperty("errors", errors);
        log.info("Validation failed trace_id={} path={} fields={}",
                problemDetail.getProperties().get("trace_id"), problemDetail.getInstance(),
                errors.stream().map(FieldProblem::field).toList());
        return ResponseEntity.badRequest().headers(headers).contentType(MediaType.APPLICATION_PROBLEM_JSON).body(problemDetail);
    }

    private ResponseEntity<Object> invalidVerificationLink(WebRequest request, InvalidVerificationTokenException.Reason reason) {
        ProblemDetail problemDetail = problem(HttpStatus.UNPROCESSABLE_CONTENT,
                "The verification link is invalid, expired or already used.",
                "/problems/verification-link-invalid", "Verification link is not valid", request);
        log.info("Email verification failed trace_id={} reason={}",
                problemDetail.getProperties().get("trace_id"), toSnakeCase(reason.name()));
        return ResponseEntity.unprocessableContent().contentType(MediaType.APPLICATION_PROBLEM_JSON).body(problemDetail);
    }

    private ProblemDetail problem(HttpStatus httpStatus, String detail, String type, String title, WebRequest request) {
        String traceId = UUID.randomUUID().toString().replace("-", "");
        String path = ((ServletWebRequest) request).getRequest().getRequestURI();
        ProblemDetail problemDetail = ProblemDetail.forStatusAndDetail(httpStatus, detail);
        problemDetail.setType(URI.create(type));
        problemDetail.setTitle(title);
        problemDetail.setInstance(URI.create(path));
        problemDetail.setProperty("trace_id", traceId);
        return problemDetail;
    }

    private static String toSnakeCase(String javaName) {
        return javaName.replaceAll("([a-z0-9])([A-Z])", "$1_$2").toLowerCase(Locale.ROOT);
    }
}
