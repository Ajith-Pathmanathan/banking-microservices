package com.banking.iam.registration;

import com.banking.iam.user.UserStatus;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class RegistrationController {
    @PostMapping("/v1/auth/register")
    public ResponseEntity<RegisterResponse> register(@Valid @RequestBody  RegisterRequest registerRequest) {
        return  ResponseEntity.ok(new RegisterResponse("ajith@gmail.com", UserStatus.PENDING_VERIFICATION.getDbValue()));
    }
}
