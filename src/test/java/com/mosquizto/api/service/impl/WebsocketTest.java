package com.mosquizto.api.service.impl;

import com.mosquizto.api.service.CollectionSearchService;
import com.mosquizto.api.service.EmbeddingService;
import com.mosquizto.api.service.VectorStoreService;
import com.mosquizto.api.security.JwtService;
import com.mosquizto.api.util.TokenType;
import io.qdrant.client.QdrantClient;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.messaging.simp.stomp.StompHeaders;
import org.springframework.messaging.simp.stomp.StompSession;
import org.springframework.messaging.simp.stomp.StompSessionHandlerAdapter;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.security.core.userdetails.User;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.web.socket.client.standard.StandardWebSocketClient;
import org.springframework.web.socket.WebSocketHttpHeaders;
import org.springframework.web.socket.messaging.WebSocketStompClient;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.Mockito.when;

@ActiveProfiles("test")
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
class WebsocketTest {

    @MockitoBean
    private CollectionSearchService collectionSearchService;

    @MockitoBean
    private EmbeddingService embeddingService;

    @MockitoBean
    private VectorStoreService vectorStoreService;

    @MockitoBean
    private QdrantClient qdrantClient;

    @MockitoBean
    private JwtService jwt;

    @MockitoBean
    private UserDetailsService users;

    @LocalServerPort
    private int port;

    @org.springframework.beans.factory.annotation.Autowired
    private tools.jackson.databind.ObjectMapper json;

    @Value("${spring.websocket.connect-endpoint}")
    private String connectEndpoint;

    private StompSession session;
    private WebSocketStompClient stompClient;

    @AfterEach
    void tearDown() {
        if (this.session != null && this.session.isConnected()) {
            this.session.disconnect();
        }
        if (stompClient != null) stompClient.stop();
    }

    @Test
    void boot4PreservesHttpSecurityJsonAndOpenApi() throws Exception {
        var client = java.net.http.HttpClient.newHttpClient();
        var unauthorized = client.send(java.net.http.HttpRequest.newBuilder(
                java.net.URI.create("http://localhost:" + port + "/notifications")).GET().build(),
                java.net.http.HttpResponse.BodyHandlers.ofString());
        assertEquals(401, unauthorized.statusCode());
        var error = json.readTree(unauthorized.body());
        assertEquals("UNAUTHORIZED", error.get("code").asText());
        assertEquals(401, error.get("status").asInt());

        var token = com.mosquizto.api.dto.response.TokenResponse.builder()
                .userId(7L).accessToken("test-access").refreshToken("test-refresh").build();
        var tokenJson = json.valueToTree(token);
        assertEquals("test-access", tokenJson.get("access_token").asText());
        assertEquals("test-refresh", tokenJson.get("refresh_token").asText());
        assertEquals(7L, tokenJson.get("user_id").asLong());
        for (String alias : java.util.List.of("collectionId", "collectionid", "collection_id")) {
            var request = json.readValue("{\"" + alias + "\":7,\"extra\":true}",
                    com.mosquizto.api.dto.request.StartStudySessionRequest.class);
            assertEquals(7, request.getCollectionId());
        }

        var docs = client.send(java.net.http.HttpRequest.newBuilder(
                java.net.URI.create("http://localhost:" + port + "/v3/api-docs")).GET().build(),
                java.net.http.HttpResponse.BodyHandlers.ofString());
        assertEquals(200, docs.statusCode());
        assertTrue(json.readTree(docs.body()).has("openapi"));
    }

    @Test
    void shouldConnectToWebsocketEndpoint() throws Exception {
        CountDownLatch latch = new CountDownLatch(1);
        var user = User.withUsername("websocket-test").password("unused").roles("USER").build();
        when(jwt.extractUsername("test-access-token", TokenType.ACCESS_TOKEN)).thenReturn(user.getUsername());
        when(users.loadUserByUsername(user.getUsername())).thenReturn(user);
        when(jwt.isValid("test-access-token", TokenType.ACCESS_TOKEN, user)).thenReturn(true);
        stompClient = new WebSocketStompClient(new StandardWebSocketClient());
        String url = "ws://localhost:" + this.port + this.connectEndpoint;
        StompHeaders connectHeaders = new StompHeaders();
        connectHeaders.add("Authorization", "Bearer test-access-token");

        this.session = stompClient.connectAsync(url, new WebSocketHttpHeaders(), connectHeaders, new StompSessionHandlerAdapter() {
            @Override
            public void afterConnected(StompSession session, StompHeaders connectedHeaders) {
                latch.countDown();
            }
        }).get(5, TimeUnit.SECONDS);

        assertTrue(this.session.isConnected());
        assertTrue(latch.await(5, TimeUnit.SECONDS));
    }
}
