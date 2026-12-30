package com.banking.iam.verification;

public class InvalidVerificationTokenException extends RuntimeException {

    private final Reason reason;

    public InvalidVerificationTokenException(Reason reason) {
        super("token is invalid, expired or already used.");
        this.reason = reason;
    }

    public Reason getReason() {
        return this.reason;
    }

    public enum Reason {
        UNKNOWN, USED, EXPIRED
    }
}
