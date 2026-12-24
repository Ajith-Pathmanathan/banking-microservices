package com.banking.iam.common;

import jakarta.validation.ConstraintValidator;
import jakarta.validation.ConstraintValidatorContext;

import java.nio.charset.StandardCharsets;

public class StrongPasswordValidator implements ConstraintValidator<StrongPassword,String> {
   private static final int MIN_CHARS = 12;
   private static final int MAX_BYTES = 72;


    @Override
    public boolean isValid(String value, ConstraintValidatorContext context) {
        if (value==null){
            return false;
        }
        return value.codePointCount(0,value.length())>= MIN_CHARS
                && value.getBytes(StandardCharsets.UTF_8).length<= MAX_BYTES
                && value.codePoints().anyMatch(Character::isUpperCase)
                && value.codePoints().anyMatch(Character::isLowerCase)
                && value.codePoints().anyMatch(Character::isDigit)
                && value.codePoints().anyMatch(this::isSpecialChar);
    }

    private boolean isSpecialChar(int codePoint) {
        return !Character.isLetterOrDigit(codePoint)&&!Character.isWhitespace(codePoint);
    }
}
