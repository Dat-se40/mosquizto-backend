# Spring Boot 4 migration

Backend uses Spring Boot 4.0.10 with JDK 17. The Boot BOM manages Spring
Framework 7.0.11, Spring Security 7.0.9, Tomcat 11.0.27, Netty 4.2.20.Final
and Thymeleaf 3.1.7.RELEASE. Springdoc 3.0.3 matches Boot 4.0; DJL tokenizers
is upgraded to 0.31.1 together with its transitive DJL API.

Migration changes:

- Use the WebMVC, AspectJ, cache, actuator and Flyway starters explicitly.
  Include Flyway's PostgreSQL database module for production migrations.
- Use Jackson 3 for application JSON, preserving Jackson annotations and
  token field names. Third-party libraries may still require Jackson 2.
- Use the new auto-configuration packages and Redis class names.
- Construct the DAO authentication provider with its UserDetailsService.
- Add OkHttp's JVM artifact, matching Meilisearch's OkHttp 5.3.2 dependency.
- Replace removed MockBean with MockitoBean in tests.
- Extract Docker layers with `jarmode=tools --layers --launcher`.

Run from the backend directory with JDK 17:

```bash
bash ./mvnw clean verify -Pcoverage --batch-mode --no-transfer-progress
```

Optional integration checks require an isolated local Redis and verified
model artifacts (the directory containing the pinned revision directory):

```bash
bash ./mvnw verify -Pcoverage \
  -Dwebsocket.redis.port=16389 \
  -Dembedding.test.model-dir=/absolute/path/to/models \
  --batch-mode --no-transfer-progress
```

The HTTP regression test covers anonymous 401 JSON, token field names,
collection ID aliases, the OpenAPI endpoint used by EKS probes, and STOMP
connection. The Redis integration test checks cross-instance notifications,
replay and user isolation. The native model test checks real inference.

Security gate thresholds and exception rules are unchanged. Jenkins must
scan the newly built Docker image before pushing to ECR. A local JAR scan
does not verify base-image OS packages or replace the image gate.

## Validation on 2026-12-15

`mvnw verify -Pcoverage` with both optional integration flags above completed
successfully on JDK 17: **63 tests, 0 failures, 0 errors, 0 skipped**. This
includes real native inference, Redis fan-out across two instances, HTTP
security JSON and the OpenAPI probe endpoint. Docker layer extraction with
the exact command in the Dockerfile also succeeded and includes JarLauncher.

The extracted Docker layout also ran `JarLauncher --prepare-model`
successfully against the verified model cache without downloading a model.

Trivy 0.76.2 scanned a CycloneDX 1.6 runtime SBOM containing 207 components:
**0 Critical, 0 Unknown, 3 High, 2 Medium, 1 Low**. The SBOM was generated
by CycloneDX Maven plugin 2.9.1 with test/provided scopes excluded. This
checks the resolved Maven dependency graph, not every file in an image.
Trivy warns that third-party SBOMs can affect detection accuracy.

Direct JAR/rootfs scanning could not complete because Java index downloads
repeatedly interrupted the WSL connection. The local Docker daemon was
unavailable. These results do not establish an image gate pass: OS packages
and bundled/unidentified components still need the unchanged Jenkins image
scan. Run Jenkins against the new commit to verify Sonar, Dependency-Check,
image scan and delivery together before Argo Sync.

References:

- [Boot 4 migration guide](https://github.com/spring-projects/spring-boot/wiki/Spring-Boot-4.0-Migration-Guide)
- [Springdoc compatibility](https://springdoc.org/#what-is-the-compatibility-matrix-of-springdoc-openapi-with-spring-boot)
- [Spring MVC security advisory](https://spring.io/security/cve-2026-47884/)
