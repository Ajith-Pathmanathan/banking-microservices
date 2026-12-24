package com.banking.iam.registration;

import com.banking.iam.common.StrongPassword;
import jakarta.validation.constraints.*;

import java.time.LocalDate;

public record RegisterRequest(
        @NotBlank(message = "is required")
        @Size(max = 254, message = "must be at most {max} characters")
        @Email(regexp = "^[A-Za-z0-9._%+'-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$",
                message = "must be a valid email address, e.g. \"maria@example.com\"")
        String email,

        @StrongPassword
        String password,

        @NotBlank(message = "is required")
        @Size(max = 254, message = "must be at most {max} characters")
        String firstName,

        @NotBlank(message = "is required")
        @Size(max = 254, message = "must be at most {max} characters")
        String lastName,

        @NotBlank(message = "is required")
        @Pattern(regexp = "^\\+[1-9]\\d{6,14}$",
                message = "must be in international format, e.g. \"+94771234567\"")
        String phoneNumber,

        @NotNull(message = "is required")
        @Past(message = "must be a date in the past, e.g. \"1991-04-23\"")
        LocalDate dateOfBirth,

        @NotNull(message = "is required")
        @AssertTrue(message = "must be true")
        Boolean acceptTerms) {
        @Override
        public String toString() {
                return "RegisterRequest[masked]";
        }
}