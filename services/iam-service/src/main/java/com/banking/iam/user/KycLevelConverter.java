package com.banking.iam.user;

import jakarta.persistence.Converter;

@Converter(autoApply = true)
public class KycLevelConverter extends DbValueConverter<KycLevel> {
    public KycLevelConverter() {
        super(KycLevel.class);
    }
}
