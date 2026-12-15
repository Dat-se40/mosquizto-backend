package com.mosquizto.api.controller;

import com.mosquizto.api.dto.request.SignInRequest;
import com.mosquizto.api.dto.response.TokenResponse;
import com.mosquizto.api.exception.GlobalExceptionHandler;
import com.mosquizto.api.security.GoogleVerifier;
import com.mosquizto.api.service.AuthenticationService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.http.MediaType;
import org.springframework.http.converter.json.JacksonJsonHttpMessageConverter;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

class AuthenticationControllerJsonTest {
    private AuthenticationService authentication;
    private MockMvc http;

    @BeforeEach
    void setUp() {
        authentication = mock(AuthenticationService.class);
        http = MockMvcBuilders.standaloneSetup(
                new AuthenticationController(authentication, mock(GoogleVerifier.class)))
                .setMessageConverters(new JacksonJsonHttpMessageConverter())
                .setControllerAdvice(new GlobalExceptionHandler()).build();
    }

    @Test
    void jsonLoginReachesAuthenticationAndReturnsTokenFieldNames() throws Exception {
        when(authentication.authenticate(any())).thenReturn(TokenResponse.builder()
                .userId(7L).accessToken("test-access").refreshToken("test-refresh").build());
        http.perform(post("/auth/login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"demo-user\",\"password\":\"sample-password&\"}"))
                .andExpect(status().isOk()).andExpect(jsonPath("$.status").value(200))
                .andExpect(jsonPath("$.data.user_id").value(7))
                .andExpect(jsonPath("$.data.access_token").value("test-access"))
                .andExpect(jsonPath("$.data.refresh_token").value("test-refresh"));
        var request = ArgumentCaptor.forClass(SignInRequest.class);
        verify(authentication).authenticate(request.capture());
        assertEquals("demo-user", request.getValue().getUsername());
        assertEquals("sample-password&", request.getValue().getPassword());
    }

    @Test
    void badCredentialsRemainUnauthorized() throws Exception {
        when(authentication.authenticate(any())).thenThrow(new BadCredentialsException("Invalid credentials"));
        http.perform(post("/auth/login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"demo-user\",\"password\":\"wrong-password\"}"))
                .andExpect(status().isUnauthorized());
        verify(authentication).authenticate(any(SignInRequest.class));
    }

    @Test
    void blankCredentialsFailValidationBeforeAuthentication() throws Exception {
        http.perform(post("/auth/login").contentType(MediaType.APPLICATION_JSON)
                        .content("{\"username\":\"\",\"password\":\"\"}"))
                .andExpect(status().isBadRequest());
        verifyNoInteractions(authentication);
    }
}
