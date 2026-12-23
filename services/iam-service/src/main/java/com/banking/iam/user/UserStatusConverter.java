package com.banking.iam.user;

import jakarta.persistence.Converter;

@Converter(autoApply = true)
public class UserStatusConverter extends DbValueConverter<UserStatus> {
    public UserStatusConverter() {
        super(UserStatus.class);
    }
}
