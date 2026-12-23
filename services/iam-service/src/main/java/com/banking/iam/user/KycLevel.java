package com.banking.iam.user;

public enum KycLevel implements DbValue {
    NONE("none"),
    BASIC("basic"),
    STANDARD("standard"),
    FULL("full");
    private final String dbValue;

    KycLevel(String dbValue) {
        this.dbValue = dbValue;
    }

    @Override
    public String getDbValue() {
        return dbValue;
    }
}
