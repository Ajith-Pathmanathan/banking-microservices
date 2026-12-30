package com.banking.iam.verification;

import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;

public record VerifyEmailRequest(
        @NotNull(message = "is required")
        @Pattern(regexp = "^[A-Za-z0-9_-]{43}$",
                message = "must be the 43-character token from the link")
        String token) {
    @Override
    public String toString() {
        return "VerifyEmailRequest[masked]";
    }
}
