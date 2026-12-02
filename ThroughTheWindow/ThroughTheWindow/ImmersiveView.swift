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

struct ImmersiveView: View {
    @State private var handOrbController = HandOrbController()
    @State private var orbLevelSource: any HandOrbLevelSource = HandOrbMicrophone()
    @State private var orbUpdates: EventSubscription?
    @Environment(AppModel.self) private var appModel

    var body: some View {
        RealityView { content in
            #if DEBUG && targetEnvironment(simulator)
            // 자세 판정 수치를 방 안에서 확인할 수 있도록 작은 패널을 둔다.
            let debugPanel = Entity()
            debugPanel.components.set(ViewAttachmentComponent(rootView: HandOrbDebugView(controller: handOrbController)))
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
            @MainActor func applyResponse(_ intensity: Float) {
                // 4cm 메시의 부모를 스케일링해 구 본체와 두 색 레이어를 함께 움직인다.
                orb.scale = .init(repeating: 0.75 + 0.25 * intensity)
                orbMaterial.emissiveIntensity = HandOrbSettings.orbEmissiveIntensity * (0.5 + 0.5 * intensity)
                orb.model?.materials = [orbMaterial]
                aurora?.components.set(OpacityComponent(opacity: 0.65 + 0.35 * intensity))
                glow?.components.set(OpacityComponent(opacity: 0.55 + 0.45 * intensity))
            }
            applyResponse(0)
            orb.isEnabled = false
            content.add(orb)
            let controller = handOrbController
            let levelSource = orbLevelSource
            orbUpdates = content.subscribe(to: SceneEvents.Update.self) { event in
                guard let target = controller.orbPosition else {
                    if orb.isEnabled {
                        orb.isEnabled = false
                        levelSource.stop()
                    }
                    return
                }
                if !orb.isEnabled {
                    orb.position = target
                    response = HandOrbResponse()
                    applyResponse(0)
                    orb.isEnabled = true
                    levelSource.start()
                    return
                }

                if let intensity = response.update(rms: levelSource.inputRMS, deltaTime: event.deltaTime) {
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
            func addBox(width: Float, height: Float, depth: Float, position: SIMD3<Float>) {
                let mesh = MeshResource.generateBox(width: width, height: height, depth: depth)
                let box = ModelEntity(mesh: mesh, materials: [roomMaterial])
                box.position = position
                // 현실 빛 대신 위의 어두운 환경 조명을 받는다
                box.components.set(ImageBasedLightReceiverComponent(imageBasedLight: darkLight))
                content.add(box)
            }

            // 바닥과 천장: 내 발밑(원점)이 방 한가운데, 천장은 같은 크기로 천장 높이에
            addBox(width: roomWidth, height: 0.01, depth: roomDepth, position: [0, 0, 0])
            addBox(width: roomWidth, height: 0.01, depth: roomDepth, position: [0, roomHeight, 0])

            // 앞벽: 가운데 통창을 비우고 양옆 조각 2개 / 뒷벽: 방 폭 전체 길이
            let wallY = roomHeight / 2  // 상자 위치는 중심점이라 높이의 절반만큼 올림
            let frontBackZ = roomDepth / 2 - wallThickness / 2
            let sideWidth = (roomWidth - windowWidth) / 2
            let sideCenterX = windowWidth / 2 + sideWidth / 2
            
            addBox(width: sideWidth, height: roomHeight, depth: wallThickness, position: [sideCenterX, wallY, -frontBackZ])  // 앞오 (-Z)
            addBox(width: sideWidth, height: roomHeight, depth: wallThickness, position: [-sideCenterX, wallY, -frontBackZ])  // 앞왼 (-Z)
            
            addBox(width: roomWidth, height: roomHeight, depth: wallThickness, position: [0, wallY, frontBackZ])   // 뒤 (+Z)

            // 왼쪽 벽과 오른쪽 벽: 앞뒤 벽 사이에 끼워서 모서리가 겹치지 않게
            let sideWallLength = roomDepth - wallThickness * 2
            let sideX = roomWidth / 2 - wallThickness / 2
            addBox(width: wallThickness, height: roomHeight, depth: sideWallLength, position: [-sideX, wallY, 0])  // 왼쪽 (-X)
            addBox(width: wallThickness, height: roomHeight, depth: sideWallLength, position: [sideX, wallY, 0])   // 오른쪽 (+X)
            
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
        }
        .task { await handOrbController.run() }
        .onDisappear {
            orbUpdates?.cancel()
            orbUpdates = nil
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
