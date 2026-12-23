package com.banking.iam.user;

import jakarta.persistence.AttributeConverter;

import java.util.HashMap;
import java.util.Map;

abstract class DbValueConverter<E extends Enum<E> & DbValue> implements AttributeConverter<E, String> {
    private final Map<String, E> constantsByDbValue = new HashMap<>();
    private final String typeName;

    public DbValueConverter(Class<E> enumType) {
        this.typeName = enumType.getName();
        for (E attribute : enumType.getEnumConstants()) {
            constantsByDbValue.put(attribute.getDbValue(), attribute);
        }
    }

    @Override
    public String convertToDatabaseColumn(E attribute) {
        return attribute == null ? null : attribute.getDbValue();
    }

    @Override
    public E convertToEntityAttribute(String dbData) {
        if (dbData == null) {
            return null;
        }
        E constant = constantsByDbValue.get(dbData);
        if (constant == null) {
            throw new IllegalArgumentException(
                    "Unknown " + typeName + " value: " + dbData);
        }
        return constant;
    }
}
