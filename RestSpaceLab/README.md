# Rest Space Lab

Vision Pro에서 세 가지 독립된 우주 환경을 살펴보는 visionOS 실험 프로젝트입니다.

- 코스믹 클리프스: 성운 사진을 여러 깊이의 레이어로 배치했습니다.
- 남쪽고리 성운: 원본과 반투명한 가스 레이어를 이용합니다.
- 은하수 별지도: NASA의 구형 별지도와 별 레이어를 사용합니다.

별, 별똥별과 부드러운 움직임은 각 장면에 추가한 연출입니다. 성운의 깊이와 움직임은 실제 관측 데이터에서 복원한 것이 아닙니다.

## 실행하기

1. Xcode에서 `RestSpaceLab/RestSpaceLab.xcodeproj`를 엽니다.
2. `RestSpaceLab` 스킴과 Apple Vision Pro 시뮬레이터 또는 기기를 선택해 실행합니다.
3. 앱에서 보고 싶은 우주를 선택합니다. Digital Crown으로 몰입도를 조절할 수 있습니다.

실제 기기에서 실행할 때는 Xcode의 Signing & Capabilities에서 각자의 개발 팀을 설정해야 할 수 있습니다. 프로젝트의 최소 대상은 visionOS 2.0입니다.

## 이미지 출처

- Cosmic Cliffs: NASA, ESA, CSA, and STScI. [원본](https://esawebb.org/images/weic2205a/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). 이미지의 크기, 투명도, 레이어 및 움직임을 수정했습니다.
- Southern Ring Nebula: NASA, ESA, CSA, and STScI. [원본](https://esawebb.org/images/weic2207b/), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). 이미지의 크기, 투명도, 레이어 및 움직임을 수정했습니다.
- Deep Star Maps 2020: NASA/Goddard Space Flight Center Scientific Visualization Studio. Gaia DR2: ESA/Gaia/DPAC. [원본과 이용 안내](https://svs.gsfc.nasa.gov/4851/). EXR 데이터를 앱용 이미지로 변환했습니다.

레이어 생성 도구는 `RestSpaceLab/Tools`에 있습니다. 원본 이미지의 사용 조건은 각 출처에서 확인하세요.
