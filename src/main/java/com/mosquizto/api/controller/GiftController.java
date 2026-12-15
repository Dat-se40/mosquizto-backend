package com.mosquizto.api.controller;

import com.mosquizto.api.dto.response.ResponseData;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;
import java.util.List;

@RestController
@Tag(name = "Gifts")
public class GiftController {
    public record Gift(int featureVersion, String title, String message, List<String> items) {}

    @GetMapping("/gift")
    @Operation(summary = "Open a demo gift", description = "Read-only demo content; no rewards are credited.")
    public ResponseData<Gift> getGift() {
        return new ResponseData<>(200, "Gift is ready", new Gift(1,
                "Một món quà nhỏ cho bạn!",
                "Chào mừng bạn đến với góc quà Mosquizto. Đây là quà demo, không cộng điểm hay vật phẩm.",
                List.of("Lời nhắn hôm nay: học một chút, tiến bộ mỗi ngày.",
                        "Thử thách vui: ôn lại 5 từ vựng yêu thích.",
                        "Bạn vừa mở được món quà bí mật của Mosquizto!")));
    }
}
