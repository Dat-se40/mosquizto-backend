# Dependency-Check build 9 remediation

Review date: 2026-12-15. The supplied Dependency-Check JSON has SHA-256
`1ca90633f44a5137ecf4a563f71af64229c52b57dc1b09c95a38510cff8e1146`,
matching its gate summary. The CVSS 9 gate blocked 18 findings:

| Source | Blocked occurrences | Change |
|---|---:|---|
| DOMPurify in two Swagger UI bundles | 16 | Remove the UI starter, retain the OpenAPI WebMVC API starter 3.0.3 |
| Kotlin stdlib 2.2.21 | 1 | Override the Kotlin BOM version to 2.4.21 |
| ONNX Runtime Java 1.11.0 | 1 | Re-review the exact existing false-positive exception |

## OpenAPI remains available

The application no longer packages or serves Swagger UI. `/v3/api-docs`
remains available for clients and EKS probes. This was an explicit product
choice: the newest WebJar checked, Swagger UI 5.36.0, still bundles
DOMPurify 3.4.17. The upstream fix for GHSA-hrxw-jjj6-2g2j is 3.5.0.
Merely overriding the Swagger WebJar version would leave affected code.

## Kotlin

The advisory for CVE-2026-53914 identifies the Kotlin Gradle plugin build
cache, while the scanned artifact was stdlib. Upgrading the managed Kotlin
family to 2.4.21 avoids keeping the old version; no Kotlin exception is added.

## Exact ONNX false-positive review

CVE-2024-7776 identifies the Python `onnx` package and its `download_model`
function. It does not identify Microsoft's `com.microsoft.onnxruntime`
Java runtime. Build 9 contains the same PURL and SHA-256 as the previously
reviewed Java artifact:

```text
pkg:maven/com.microsoft.onnxruntime/onnxruntime@1.11.0
4d0c5620a8d9f1c7dcd4da3be5794ff63604fd5f9dfc8a4df9acaad320836d63
```

Only this exception is renewed, until 2027-01-15. Other ONNX CVEs, changed
artifacts and Trivy findings do not inherit it. The three expired Spring 6
exceptions remain expired. Gate thresholds and missing-score behavior are
unchanged; unscored findings are still blocked.

## Validation

- Clean JDK 17 build: 63 tests, 0 failures, 0 errors, 0 skipped, including
  real ONNX inference and cross-instance Redis/WebSocket delivery.
- Security policy tests: 13 passed. CI script tests: 5 passed against a
  mock backend without a Swagger UI route. The smoke script now checks
  OpenAPI and authentication without requiring the removed UI.
- Packaged JAR inspection: no Swagger UI WebJar, OpenAPI API starter 3.0.3
  present, Kotlin stdlib 2.4.21 present and old stdlib absent.
- Trivy 0.76.2 scan of the new 204-component runtime SBOM using the
  vulnerability database downloaded on 2026-12-15: 0 Critical, 0 Unknown,
  3 High, 2 Medium and 1 Low. This is not an image scan and does not cover
  base-image OS packages or every embedded component.
- Dependency-Check 13.0.0 using the local cached NVD database: 5 findings,
  1 exact ONNX exception, 0 blocked at CVSS 9. **The cached NVD database was
  last checked on 2026-11-07**, so this does not establish a current scan
  pass. The .NET assembly analyzer still reports its missing .NET 8 runtime.
- Jenkins must rerun Dependency-Check and the actual Docker image scan
  with its current databases before publishing. No threshold was lowered.

References:

- [DOMPurify advisory](https://github.com/cure53/DOMPurify/security/advisories/GHSA-hrxw-jjj6-2g2j)
- [Kotlin advisory](https://github.com/advisories/GHSA-r937-wjx7-w2jp)
- [ONNX Python advisory](https://github.com/advisories/GHSA-h36j-8vv3-cj52)
