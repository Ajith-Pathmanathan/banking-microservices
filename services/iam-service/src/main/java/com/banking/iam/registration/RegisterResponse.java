package com.banking.iam.registration;

public record RegisterResponse(String email, String status) {
    private static final String VERIFICATION_PENDING = "verification_pending";

    public static RegisterResponse pending(String email) {
        return new RegisterResponse(email, VERIFICATION_PENDING);
    }

}
