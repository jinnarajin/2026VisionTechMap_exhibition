//
//  ImmersiveView.swift
//  ThroughTheWindow
//
//  Created by Seojin Lee on 11/10/26.
//

import Foundation
import SwiftUI
import RealityKit
import RealityKitContent
import UIKit

struct ImmersiveView: View {
    @State private var handOrbController = HandOrbController()
    @State private var orbLevelSource: any HandOrbLevelSource = HandOrbMicrophone()
    @State private var orbUpdates: EventSubscription?
    @State private var curtainUpdates: EventSubscription?
    @Environment(AppModel.self) private var appModel
    #if DEBUG && targetEnvironment(simulator)
    @State private var orbPreview = HandOrbPreview.off
    #endif

    var body: some View {
        RealityView { content in
            #if DEBUG
            // 자세 판정과 듣기 상태를 방 안에서 확인할 수 있도록 작은 패널을 둔다.
            let debugPanel = Entity()
            #if targetEnvironment(simulator)
            let controls = HandOrbDebugView(controller: handOrbController, preview: $orbPreview)
            #else
            let controls = HandOrbDebugView(controller: handOrbController)
            #endif
            debugPanel.components.set(ViewAttachmentComponent(rootView: controls))
            debugPanel.position = [0, 1.25, -0.8]
            content.add(debugPanel)
            #endif

            // 두 손의 자세를 인식하면 표시하는 흰 구.
            var orbMaterial = PhysicallyBasedMaterial()
            orbMaterial.baseColor = .init(tint: .white)
            orbMaterial.roughness = .init(floatLiteral: 1.0)
            // 방의 조명과 별개로 구 표면 자체가 흰빛을 내도록 한다.
            orbMaterial.emissiveColor = .init(color: .white)
            orbMaterial.emissiveIntensity = HandOrbSettings.orbEmissiveIntensity
            orbMaterial.blending = .transparent(opacity: .init(floatLiteral: 0.9))
            let auroraTint = UIColor(red: 0.43, green: 0.26, blue: 0.91, alpha: 1)
            var completedMaterial = orbMaterial
            completedMaterial.baseColor = .init(tint: auroraTint)
            completedMaterial.emissiveColor = .init(color: auroraTint)
            completedMaterial.emissiveIntensity = HandOrbSettings.orbEmissiveIntensity * 0.5
            completedMaterial.blending = .transparent(opacity: .init(floatLiteral: 0.45))

            let orb = ModelEntity(
                mesh: .generateSphere(radius: HandOrbSettings.orbMaximumRadius),
                materials: [orbMaterial]
            )
            // 흰 구가 기존 월광에 그림자를 만들지 않도록 한다.
            orb.components.set(DynamicLightShadowComponent(castsShadow: false))
            orb.name = "HandOrb"
            let facingViewer = Entity()
            facingViewer.components.set(BillboardComponent())
            let auroraColors = Entity()
            let glow = try? HandOrbGlow.makeEntity()
            let aurora = try? HandOrbAurora.makeEntity()
            if let glow {
                auroraColors.addChild(glow)
            }
            if let aurora {
                auroraColors.addChild(aurora)
            }
            // 같은 부모를 회전시켜 안쪽 색과 바깥 번짐의 방향을 맞춘다.
            facingViewer.addChild(auroraColors)
            orb.addChild(facingViewer)
            var auroraPhase: Float = 0
            var response = HandOrbResponse()
            var isListening = false
            var showedCompletedOrb = false
            @MainActor func applyResponse(_ intensity: Float, completed: Bool = false) {
                // 4cm 메시의 부모를 스케일링해 구 본체와 두 색 레이어를 함께 움직인다.
                orb.scale = .init(repeating: 0.75 + 0.25 * intensity)
                orbMaterial.emissiveIntensity = HandOrbSettings.orbEmissiveIntensity * (0.5 + 0.5 * intensity)
                orb.model?.materials = [completed ? completedMaterial : orbMaterial]
                aurora?.components.set(OpacityComponent(opacity: 0.65 + 0.35 * intensity))
                glow?.components.set(OpacityComponent(opacity: 0.55 + 0.45 * intensity))
            }
            applyResponse(0)
            orb.isEnabled = false
            content.add(orb)
            let controller = handOrbController
            let levelSource = orbLevelSource
            orbUpdates = content.subscribe(to: SceneEvents.Update.self) { event in
                // 구를 그리기 전에 자세와 새 측정값으로 듣기 상태를 먼저 진행한다.
                controller.advanceListening(with: levelSource, now: ProcessInfo.processInfo.systemUptime)
                // 마이크는 구가 보이는지가 아니라 듣는 중인지에 맞춰 켜고 끈다.
                // 완료되면 구는 남고, 더 듣지 않는다.
                var shouldListen = controller.isListening
                var target = controller.orbPosition
                var completed = controller.isListeningComplete
                #if DEBUG && targetEnvironment(simulator)
                if orbPreview != .off {
                    shouldListen = false
                    target = [0, 1.05, -0.8]
                    completed = orbPreview == .completed
                }
                #endif
                if shouldListen != isListening {
                    isListening = shouldListen
                    if isListening {
                        levelSource.start()
                    } else {
                        levelSource.stop()
                    }
                }
                guard let target else {
                    orb.isEnabled = false
                    return
                }
                if !orb.isEnabled {
                    orb.position = target
                    response = HandOrbResponse()
                    applyResponse(0, completed: completed)
                    showedCompletedOrb = completed
                    orb.isEnabled = true
                }

                if completed != showedCompletedOrb {
                    showedCompletedOrb = completed
                    response = HandOrbResponse()
                    applyResponse(0, completed: completed)
                }
                if !completed, let intensity = response.update(rms: levelSource.inputRMS, deltaTime: event.deltaTime) {
                    applyResponse(intensity)
                }

                // 손이 멈춰 있어도 구 안에 번진 색이 천천히 흐른다.
                auroraPhase = (auroraPhase + Float(event.deltaTime) * 0.85).truncatingRemainder(dividingBy: 2 * .pi)
                auroraColors.orientation = simd_quatf(angle: auroraPhase, axis: [0, 0, 1])

                // 손 추적 목표 사이를 렌더링 프레임마다 부드럽게 따라간다.
                let offset = target - orb.position
                let distance = simd_length(offset)
                let deadZone: Float = 0.008
                guard distance > deadZone else { return }
                let blend = Float(1 - exp(-event.deltaTime / HandOrbSettings.orbSmoothingTime))
                orb.position += offset * ((1 - deadZone / distance) * blend)
            }

            // 방 크기 (미터)
            let roomWidth: Float = 3      // 좌우 (X)
            let roomDepth: Float = 3      // 앞뒤 (Z)
            let roomHeight: Float = 2.5   // 천장 높이 (Y)
            let wallThickness: Float = 0.1
            let windowWidth: Float = 1.2

            // 바닥과 벽이 함께 쓰는 어두운 재질
            let roomMaterial = SimpleMaterial(color: .darkGray,roughness: 1.0, isMetallic: false)
            // 방(바닥·벽·천장) 재질: 빛을 받지 않는 완전 검정. 어떤 조명에서도 새까맣다
            let wallMaterial = UnlitMaterial(color: .black)

            // 어두운 환경 조명: mixed 몰입에서 현실 공간의 밝기가 방에 섞이지 않게,
            // 방은 이 검은 환경 빛만 받는다. 그래서 창으로 들어오는 달빛만 방을 비춘다.
            let darkLight = Entity()
            let blackPixel = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
            if let blackPixel, let environment = try? await EnvironmentResource(equirectangular: blackPixel) {
                darkLight.components.set(ImageBasedLightComponent(source: .single(environment)))
            }
            content.add(darkLight)

            // 상자 하나를 만들어 위치에 놓는 반복 작업을 함수로 묶음
            func addBox(width: Float, height: Float, depth: Float, position: SIMD3<Float>, material: any RealityKit.Material) {
                let mesh = MeshResource.generateBox(width: width, height: height, depth: depth)
                let box = ModelEntity(mesh: mesh, materials: [material])
                box.position = position
                // 현실 빛 대신 위의 어두운 환경 조명을 받는다
                box.components.set(ImageBasedLightReceiverComponent(imageBasedLight: darkLight))
                content.add(box)
            }

            // 바닥과 천장: 내 발밑(원점)이 방 한가운데, 천장은 같은 크기로 천장 높이에
            addBox(width: roomWidth, height: 0.01, depth: roomDepth, position: [0, 0, 0], material: wallMaterial)  // 바닥도 완전 검정
            addBox(width: roomWidth, height: 0.01, depth: roomDepth, position: [0, roomHeight, 0], material: wallMaterial)  // 천장도 완전 검정

            // 앞벽: 가운데 통창을 비우고 양옆 조각 2개 / 뒷벽: 방 폭 전체 길이
            let wallY = roomHeight / 2  // 상자 위치는 중심점이라 높이의 절반만큼 올림
            let frontBackZ = roomDepth / 2 - wallThickness / 2
            let sideWidth = (roomWidth - windowWidth) / 2
            let sideCenterX = windowWidth / 2 + sideWidth / 2
            
            addBox(width: sideWidth, height: roomHeight, depth: wallThickness, position: [sideCenterX, wallY, -frontBackZ], material: wallMaterial)  // 앞오 (-Z)
            addBox(width: sideWidth, height: roomHeight, depth: wallThickness, position: [-sideCenterX, wallY, -frontBackZ], material: wallMaterial)  // 앞왼 (-Z)
            
            addBox(width: roomWidth, height: roomHeight, depth: wallThickness, position: [0, wallY, frontBackZ], material: wallMaterial)   // 뒤 (+Z)

            // 왼쪽 벽과 오른쪽 벽: 앞뒤 벽 사이에 끼워서 모서리가 겹치지 않게
            let sideWallLength = roomDepth - wallThickness * 2
            let sideX = roomWidth / 2 - wallThickness / 2
            addBox(width: wallThickness, height: roomHeight, depth: sideWallLength, position: [-sideX, wallY, 0], material: wallMaterial)  // 왼쪽 (-X)
            addBox(width: wallThickness, height: roomHeight, depth: sideWallLength, position: [sideX, wallY, 0], material: wallMaterial)   // 오른쪽 (+X)
            
            // 우주 배경
            let universeSize: Float = 68
            let universeMesh = MeshResource.generateSphere(radius: universeSize)
            var universeMaterial = UnlitMaterial(color: .black)
            if let universeTexture = try? await TextureResource(named: "DeepStarGalaxy") {
                universeMaterial = UnlitMaterial(texture: universeTexture)
            }
            universeMaterial.faceCulling = .front
            let universeEntity = ModelEntity(mesh: universeMesh, materials: [universeMaterial])
            content.add(universeEntity)
            
            let universeStarSize: Float = 30
            let universeStarMesh = MeshResource.generateSphere(radius: universeStarSize)
            var universeStarMaterial = UnlitMaterial()
            if let universeStarTexture = try? await TextureResource(named: "DeepStarForeground") {
                universeStarMaterial = UnlitMaterial(texture: universeStarTexture)
            }
            universeStarMaterial.faceCulling = .front
            universeStarMaterial.blending = .transparent(opacity: 1.0)
            let universeStarEntity = ModelEntity(mesh: universeStarMesh, materials: [universeStarMaterial])
            content.add(universeStarEntity)
            
            let moonPosition: SIMD3<Float> = [0, 10, -30]
            if appModel.showsMoon {
                // 달
                let moonMesh = MeshResource.generateSphere(radius: 5)
                var moonMaterial = UnlitMaterial(color: .white)
                if let moonTexture = try? await TextureResource(named: "lroc_color_2k") {
                    moonMaterial = UnlitMaterial(texture: moonTexture)
                }
                let moonEntity = ModelEntity(mesh: moonMesh, materials: [moonMaterial])
                moonEntity.position = moonPosition
                content.add(moonEntity)
            } else {
                // 성운: 세 겹(배경, 껍질, 빛)
                let nebulaLayers: [(name: String, width: Float, z: Float)] = [
                    ("SouthernRingBackdrop", 46, -25),
                    ("SouthernRingShell", 37, -20),
                    ("SouthernRingGlow", 32, -17)
                ]
                for layer in nebulaLayers {
                    guard let texture = try? await TextureResource(named: layer.name) else { continue }
                    var material = UnlitMaterial(texture: texture)
                    material.blending = .transparent(opacity: 1.0)  // 투명한 부분이 비치게
                    // 이미지 비율(2048×1907)에 맞춰 높이를 정한다
                    let mesh = MeshResource.generatePlane(width: layer.width, height: layer.width * 0.93125)
                    let nebulaEntity = ModelEntity(mesh: mesh, materials: [material])
                    nebulaEntity.position = [0, 1, layer.z]
                    content.add(nebulaEntity)
                }
            }
            
            
            // 달빛
            let moonLight = Entity()
            // 빛
            moonLight.components.set(DirectionalLightComponent(color:.white, intensity: 1000))
            // 그림자
            moonLight.components.set(DirectionalLightComponent.Shadow())
            moonLight.look(at: .zero, from: moonPosition, relativeTo:nil)
            content.add(moonLight)
            
            // 커튼: 왼쪽(-1)과 오른쪽(+1) 두 장. 장마다 천 계산 루트를 따로 두어 바람을 따로 준다
            // (바람이 왼쪽 커튼은 왼쪽으로, 오른쪽 커튼은 오른쪽으로 밀어야 가운데가 벌어지니까)
            var curtainRoots: [(root: Entity, side: Float)] = []
            for side: Float in [-1, 1] {
                let root = Entity()
                var simulation = ClothSimulationComponent()
                simulation.dampingFactor = 0.5   // 공기 저항(0~1). 클수록 흔들림이 빨리 잦아든다
                root.components.set(simulation)
                root.position = [0, 0, -1.38]   // 앞벽(-1.45) 바로 안쪽
                content.add(root)
                curtainRoots.append((root, side))
            }

            // 바람: 커튼을 좌우로만 민다 (방 안쪽으로는 밀지 않는다)
            // 바람 값이 +이면 두 커튼이 바깥으로 벌어져 틈으로 빛이 새고, -이면 가운데로 모여 더 겹친다
            var windTime: Double = 0
            // 창밖 별똥별 (바람과 같은 시계를 쓴다)
            let shootingStar = ShootingStar.makeEntity()
            content.add(shootingStar)
            curtainUpdates = content.subscribe(to: SceneEvents.Update.self) { event in
                windTime += event.deltaTime
                ShootingStar.update(shootingStar, elapsed: windTime)
                let sideWind: Float = 0.0015  // 좌우로 미는 최대 세기. 클수록 많이 벌어지고 많이 겹친다
                for (root, side) in curtainRoots {
                    // 자연스러운 바람: 빠르기가 서로 나누어떨어지지 않는 물결들을 섞어 같은 모양이 잘 반복되지 않게 한다
                    // 커튼마다 시작점(phase)을 조금 다르게 해서 두 장이 거울처럼 똑같이 움직이지 않게 한다
                    let t = windTime + (side > 0 ? 3.7 : 0)
                    let slow = sin(t * 0.37) * (0.6 + 0.4 * cos(t * 0.13))   // 느린 큰 흔들림. cos를 곱해 세기가 천천히 커졌다 작아진다
                    let flutter = 0.3 * sin(t * 1.07 + cos(t * 0.23))        // 빠르고 작은 떨림. cos를 더해 박자가 조금씩 어긋난다
                    let sway = Float(slow + flutter)                          // 대략 -1.3 ~ +1.3
                    // 모이는 쪽(-)은 30%만: 커튼이 가운데로 모여도 완전히 닫히지(암막) 않고 틈이 조금 남게 한다
                    let gentleSway = sway > 0 ? sway : sway * 0.3
                    root.components[ClothSimulationComponent.self]?.wind = [side * gentleSway * sideWind, 0, 0]
                }
            }

            let curtainWidth: Float = 0.75   // 한 장 폭. 통창(1.2m) 양옆 벽을 약 15cm씩 덮을 만큼 넉넉하게
            let curtainHeight: Float = 2.5   // 바닥부터 천장까지
            
            // 커튼 천
            // 주름: 커튼 폭보다 2배 넓은 천을 접어서 물결 모양으로 모은다
            let gather: Float = 2.0          // 천을 몇 배 모을지. 클수록 주름이 촘촘하고 두툼하다
            let pleatSpacing: Float = 0.15   // 주름 하나(골+마루)의 길이(m)
            let pleatDepth: Float = 0.06     // 주름이 앞뒤로 튀어나오는 깊이(m). 클수록 두껍게 보인다
            if let flatCloth = try? ClothMeshResource.patch(size: [curtainWidth * gather, curtainHeight], targetEdgeLength: 0.018) {  // 점 사이 간격(m). 작을수록 점·삼각형이 많아져 부드럽지만 계산이 무거워진다
                // 평평한 천의 점들을 옮겨 주름 잡힌 모양을 만든다 (천은 누운 상태라 y가 앞뒤 방향)
                let pleatedPositions = (0..<UInt32(flatCloth.vertexCount)).map { index -> SIMD3<Float> in
                    let point = flatCloth.position(at: index)
                    return [point.x / gather, pleatDepth * sin(point.x * 2 * .pi / pleatSpacing), point.z]
                }
                let triangles = (0..<UInt32(flatCloth.indexCount)).map { flatCloth.vertexIndex(at: $0) }
                guard let clothMesh = try? ClothMeshResource(positions: pleatedPositions, triangleIndices: triangles) else { return }

                // 화면에 그릴 모양: 천 계산용 모양과 같은 점과 삼각형으로 만든다
                var descriptor = MeshDescriptor()
                descriptor.positions = MeshBuffer(pleatedPositions)
                descriptor.primitives = .triangles(triangles)

                // 천 계산. 윗단 점들은 움직이지 않게 고정해서 천이 떨어지지 않고 매달리게 한다
                var body = ClothBodyComponent(mesh: clothMesh)
                body.mass = 5  // 천 전체 무게(kg, 기본 1). 무거울수록 바람에 덜 흔들려 암막 커튼처럼 묵직하다
                let topPoints = clothMesh.vertices(in: .box(ClothBoxShape(size: [curtainWidth + 0.1, pleatDepth * 2 + 0.02, 0.02])),
                                                   center: [0, 0, -curtainHeight / 2])
                body.motionTypes.set(vertexIndices: topPoints, value: .kinematic)

                // 암막 재질: 빛을 받지 않는 완전 검정. 어떤 조명에서도 새까맣다. 앞뒤 모두 보이게
                var curtainMaterial = UnlitMaterial(color: .black)
                curtainMaterial.faceCulling = .none

                // 바람이 없을 때도 가운데에 1cm 틈을 남긴다. 완전히 닫힌 암막이 되지 않게
                let gap: Float = 0.01
                for (root, side) in curtainRoots {
                    let curtain = Entity()                                          // ① 물체를 만든다
                    curtain.components.set(body)                                    // ② 천 계산을 붙인다
                    // 화면에 그릴 모양은 장마다 따로 만든다 (각자 따로 휘어야 하니까)
                    if let visualMesh = try? MeshResource.generate(from: [descriptor]) {
                        curtain.components.set(ModelComponent(mesh: visualMesh, materials: [curtainMaterial]))  // 화면에 보이게
                    }
                    curtain.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) // ③ 누운 천을 세운다
                    curtain.position.x = side * (gap / 2 + curtainWidth / 2)         // 가운데에서 틈 절반 + 천 폭 절반만큼
                    curtain.position.y = 1.25                                       // ④ 바닥부터 천장까지 오게 올린다
                    root.addChild(curtain)                                          // ⑤ 그 커튼의 천 계산 루트 안에 넣는다
                }
            }
        }
        .task { await handOrbController.run() }
        .onDisappear {
            orbUpdates?.cancel()
            orbUpdates = nil
            curtainUpdates?.cancel()
            curtainUpdates = nil
            orbLevelSource.stop()
            handOrbController.stop()
        }
    }
}

private struct HandOrbResponse {
    private var intensity: Float = 0
    private var startIntensity: Float = 0
    private var targetIntensity: Float = 0
    private var elapsed: TimeInterval = 0
    private let duration: TimeInterval = 0.14

    mutating func update(rms: Float, deltaTime: TimeInterval) -> Float? {
        let target = min(max(rms * 15, 0), 1)
        if target != targetIntensity {
            // 새 입력이 들어오면 현재 화면의 값에서 다시 보간한다.
            startIntensity = intensity
            targetIntensity = target
            elapsed = 0
        }
        guard intensity != targetIntensity else { return nil }
        elapsed = min(elapsed + deltaTime, duration)
        let progress = Float(elapsed / duration)
        let remaining = 1 - progress
        let easeOut = 1 - remaining * remaining * remaining
        intensity = elapsed == duration
            ? targetIntensity
            : startIntensity + (targetIntensity - startIntensity) * easeOut
        return intensity
    }
}

#Preview(immersionStyle: .mixed) {
    ImmersiveView()
        .environment(AppModel())
}
