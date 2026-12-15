package com.mosquizto.api;

import com.mosquizto.api.service.CollectionSearchService;
import com.mosquizto.api.service.EmbeddingService;
import com.mosquizto.api.service.VectorStoreService;
import io.qdrant.client.QdrantClient;
import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.context.ActiveProfiles;

@ActiveProfiles("test")
@SpringBootTest
class MosquiztoBackendApplicationTests {

	@MockitoBean
	private CollectionSearchService collectionSearchService;

	@MockitoBean
	private EmbeddingService embeddingService;

	@MockitoBean
	private VectorStoreService vectorStoreService;

	@MockitoBean
	private QdrantClient qdrantClient;

	@Test
	void contextLoads() {
	}

}
