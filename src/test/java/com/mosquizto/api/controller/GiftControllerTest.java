package com.mosquizto.api.controller;

import org.junit.jupiter.api.Test;
import org.springframework.http.converter.json.JacksonJsonHttpMessageConverter;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

class GiftControllerTest {
    @Test
    void returnsTheVersionedGiftContractExpectedByAndroid() throws Exception {
        var http = MockMvcBuilders.standaloneSetup(new GiftController())
                .setMessageConverters(new JacksonJsonHttpMessageConverter()).build();
        http.perform(get("/gift"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value(200))
                .andExpect(jsonPath("$.data.featureVersion").value(1))
                .andExpect(jsonPath("$.data.title").isNotEmpty())
                .andExpect(jsonPath("$.data.message").isNotEmpty())
                .andExpect(jsonPath("$.data.items.length()").value(3));
    }
}
