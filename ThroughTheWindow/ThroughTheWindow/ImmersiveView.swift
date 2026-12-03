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
    @State private var orbLevelSource: any HandOrbLevelSource = HandOrbVoiceEcho()
    @State private var orbUpdates: EventSubscription?
    @State private var curtainUpdates: EventSubscription?
    // 손 위치를 RealityKit에서 읽을 수 있게 해 주는 세션 (커튼을 손으로 밀기 위해)
    @State private var handSession = SpatialTrackingSession()
    // 커튼을 집는 손 역할. 커튼마다 하나씩 (천 계산 루트 안에 있어야 그 커튼을 잡을 수 있다)
    @State private var curtainGrabbers: [Entity] = []
    // 집기 시작할 때 "손 위치 → 커튼 면" 차이. 손짓 상자 앞면을 짚어도 실제 커튼 면을 잡도록 더해 준다
    @State private var grabOffset: SIMD3<Float>?
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        RealityView { content in
            let textures = await appModel.roomTextures()
            var roomAssembled = false
            // 장면 전체를 담는 부모. 이 부모의 투명도를 낮춰 우주와 방을 한꺼번에 사라지게 한다 (#47).
            let world = Entity()
            #if DEBUG
            // 자세 판정과 듣기 상태를 방 안에서 확인할 수 있도록 작은 패널을 둔다.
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
            var isListening = false
            // 별을 하나라도 달았는지. 단 별은 손의 구와 다른 물체라서 손을 따라가지 않는다.
            var launched = false
            // 별을 단 직후에는 손을 한 번 풀 때까지 새 구를 띄우지 않는다 (같은 동작으로 별이 연달아 달리지 않게).
            var waitingForRelease = false
            // 현실로 돌아오기: 별이 다 날아간 뒤 방 안에 1초 머물면 장면이 서서히 사라진다.
            var sinceLaunch: TimeInterval = 0
            var insideRoomFor: TimeInterval = 0
            var fadeElapsed: TimeInterval?
            let appModel = appModel
            let dismiss = dismissImmersiveSpace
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
                if roomAssembled && !appModel.isRoomReady {
                    appModel.isRoomReady = true
                }
                // 구를 그리기 전에 자세와 새 측정값으로 듣기 상태를 먼저 진행한다.
                controller.advanceListening(with: levelSource, now: ProcessInfo.processInfo.systemUptime)
                // 마이크와 울림은 구가 보이는지가 아니라 듣는 중인지에 맞춰 켜고 끈다.
                // 완료되면 구는 남고, 더 듣지도 울리지도 않는다.
                if controller.isListening != isListening {
                    isListening = controller.isListening
                    if isListening {
                        levelSource.start()
                    } else {
                        levelSource.stop()
                    }
                }
                // 손이 멈춰 있어도, 별을 단 뒤에도 구 안에 번진 색이 천천히 흐른다.
                auroraPhase = (auroraPhase + Float(event.deltaTime) * 0.85).truncatingRemainder(dividingBy: 2 * .pi)
                auroraColors.orientation = simd_quatf(angle: auroraPhase, axis: [0, 0, 1])
                if let elapsed = fadeElapsed {
                    guard elapsed < HandOrbSettings.returnFadeDuration else { return }
                    let next = elapsed + event.deltaTime
                    fadeElapsed = next
                    let opacity = Float(max(0, 1 - next / HandOrbSettings.returnFadeDuration))
                    world.components.set(OpacityComponent(opacity: opacity))
                    if next >= HandOrbSettings.returnFadeDuration {
                        // 다 사라지면 몰입 공간을 닫아 현실로 돌아온다.
                        appModel.immersiveSpaceState = .inTransition
                        Task { await dismiss() }
                    }
                    return
                }
                if launched {
                    // 마지막 별이 다 날아간 뒤 방 안에 1초 머물면 서서히 사라지기 시작한다.
                    sinceLaunch += event.deltaTime
                    let landed = sinceLaunch >= HandOrbSettings.launchDuration
                    insideRoomFor = landed && controller.isInsideRoom ? insideRoomFor + event.deltaTime : 0
                    if insideRoomFor >= HandOrbSettings.returnDelay {
                        fadeElapsed = 0
                        orb.isEnabled = false
                        return
                    }
                }

                // 별이 완성된 뒤 두 손을 벌리면 별이 손을 떠나 1m 앞으로 스스로 날아가 고정된다 (#47).
                // 손바닥 자세가 풀려 구가 꺼지기 전에 먼저 확인한다.
                let star: SIMD3<Float>? = orb.isEnabled && !waitingForRelease && controller.releasesStar
                    ? orb.position + SIMD3<Float>(0, 0, -HandOrbSettings.starTravelDistance)
                    : nil
                if let star {
                    // 손의 구를 그 자리에 복제해 UUID를 붙인 새 별로 만든다. 손의 구는 꺼서 다음 별을 기다린다.
                    let id = UUID()
                    let placed = orb.clone(recursive: true)
                    placed.name = id.uuidString
                    #if DEBUG
                    print("[Star] 고정 \(id.uuidString) · 도착 \(star) · 별 \(appModel.placedStars.count + 1)개")
                    #endif
                    world.addChild(placed, preservingWorldTransform: true)
                    var landing = placed.transform
                    landing.translation = star
                    placed.move(to: landing, relativeTo: nil, duration: HandOrbSettings.launchDuration, timingFunction: .easeOut)
                    appModel.placedStars[id] = star
                    orb.isEnabled = false
                    controller.consumeStar()
                    waitingForRelease = true
                    launched = true
                    sinceLaunch = 0
                    return
                }

                guard let target = controller.orbPosition else {
                    // 완성된 별은 자세가 풀려도 꺼지지 않고 기다린다. 손을 벌리면 위에서 날아간다.
                    if orb.isEnabled, controller.isStarReady { return }
                    orb.isEnabled = false
                    waitingForRelease = false
                    return
                }
                if waitingForRelease { return }
                if !orb.isEnabled {
                    orb.position = target
                    response = HandOrbResponse()
                    applyResponse(0)
                    orb.isEnabled = true
                    return
                }

                if let intensity = response.update(rms: levelSource.inputRMS, deltaTime: event.deltaTime) {
                    applyResponse(intensity)
                }

                // 첫 반사음이 구가 있는 방향에서 들리도록 머리 기준 위치를 넘긴다.
                // 울림이 나는 동안에만 머리 위치를 읽는다.
                if isListening, let fromHead = controller.positionFromHead(orb.position) {
                    levelSource.setEchoPosition(fromHead)
                }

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
            if let universeTexture = textures["DeepStarGalaxy"] {
                universeMaterial = UnlitMaterial(texture: universeTexture)
            }
            universeMaterial.faceCulling = .front
            let universeEntity = ModelEntity(mesh: universeMesh, materials: [universeMaterial])
            content.add(universeEntity)
            
            let universeStarSize: Float = 30
            let universeStarMesh = MeshResource.generateSphere(radius: universeStarSize)
            var universeStarMaterial = UnlitMaterial()
            if let universeStarTexture = textures["DeepStarForeground"] {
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
                if let moonTexture = textures["lroc_color_2k"] {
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
                    guard let texture = textures[layer.name] else { continue }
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

                // 집게: 핀치한 곳 주변 작은 공 범위 안의 천 점들을 잡아서 끌고 다닌다
                var grab = ClothGrabComponent(mode: .volume(shape: .sphere(ClothSphereShape(radius: 0.08))))
                grab.falloff = .enabled  // 공 가장자리로 갈수록 약하게 끌어서, 잡은 곳만 묵직하게 따라오게 한다
                let grabber = Entity(components: [grab])
                root.addChild(grabber)
                curtainGrabbers.append(grabber)

            }

            // 손: 양손 손바닥을 따라다니는 기준점 (손 추적이 위치를 채워 준다)
            let palms = [AnchorEntity(.hand(.left, location: .palm)), AnchorEntity(.hand(.right, location: .palm))]
            for palm in palms { content.add(palm) }
            // 커튼을 미는 보이지 않는 공. 천은 자기 천 계산 루트 안의 충돌체에만 부딪히므로 커튼마다 양손 공을 둔다
            var handPushers: [Entity] = []
            for (root, _) in curtainRoots {
                for _ in palms {
                    let pusher = Entity(components: [ClothColliderComponent(shape: .sphere(ClothSphereShape(radius: 0.07)))])
                    root.addChild(pusher)
                    handPushers.append(pusher)
                }
            }

            // 바람: 커튼을 좌우로만 민다 (방 안쪽으로는 밀지 않는다)
            // 바람 값이 +이면 두 커튼이 바깥으로 벌어져 틈으로 빛이 새고, -이면 가운데로 모여 더 겹친다
            var windTime: Double = 0
            // 창밖 별똥별 (바람과 같은 시계를 쓴다)
            let shootingStar = ShootingStar.makeEntity()
            content.add(shootingStar)
            curtainUpdates = content.subscribe(to: SceneEvents.Update.self) { event in
                windTime += event.deltaTime
                // 미는 공을 매 프레임 손바닥 위치로 옮긴다 (커튼1-왼손, 커튼1-오른손, 커튼2-왼손, 커튼2-오른손 순서)
                for (index, pusher) in handPushers.enumerated() {
                    let palm = palms[index % palms.count]
                    pusher.setPosition(palm.position(relativeTo: nil), relativeTo: nil)
                }
                let sideWind: Float = 0.0036  // 좌우로 미는 최대 세기 (무게 12kg 기준. 5kg 때 0.0015와 같은 흔들림). 클수록 많이 벌어지고 많이 겹친다
                ShootingStar.update(shootingStar, elapsed: windTime)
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

            // 지금까지 장면에 넣은 것을 모두 world 아래로 옮긴다. (아래 커튼 천은 이미 옮긴 루트 안에 붙는다)
            // 손 기준점(AnchorEntity)은 손을 따라가야 하니 옮기지 않는다.
            for entity in Array(content.entities) where !(entity is AnchorEntity) { world.addChild(entity) }
            content.add(world)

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
                body.mass = 12  // 천 전체 무게(kg, 기본 1). 무거울수록 바람에 덜 흔들려 암막 커튼처럼 묵직하다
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
            roomAssembled = true


            // 손으로 집을 수 있는 영역: 커튼 앞을 덮는 보이지 않는 상자. 핀치하면 이 상자가 손짓을 받는다
            // (천이 부딪히는 충돌체가 아니라 손짓만 받는 상자라서 커튼 움직임에는 영향이 없다)
            let curtainTouchArea = Entity()
            curtainTouchArea.components.set(InputTargetComponent())
            curtainTouchArea.components.set(CollisionComponent(shapes: [.generateBox(size: [1.6, 2.5, 0.3])]))
            curtainTouchArea.position = [0, 1.25, -1.38]
            content.add(curtainTouchArea)
        }
        // 커튼 집어서 끌기: 핀치한 곳의 천을 잡고, 손을 움직이는 대로 끌고, 놓으면 천이 다시 자유롭게 움직인다
        .gesture(
            DragGesture(minimumDistance: 0)
                .targetedToAnyEntity()
                .onChanged { value in
                    // 손 위치를 장면(미터) 좌표로 바꾼다
                    let handPosition = value.convert(value.location3D, from: .local, to: .scene)
                    guard let offset = grabOffset else {
                        // 첫 순간: 집게를 짚은 곳의 커튼 면(z = -1.38)으로 먼저 옮기기만 한다.
                        // 같은 순간에 잡기를 켜면 집게가 아직 원래 자리(커튼 아래 끝)에 있는 것으로 계산돼 아래를 잡는다
                        let offset: SIMD3<Float> = [0, 0, -1.38 - handPosition.z]
                        grabOffset = offset
                        for grabber in curtainGrabbers { grabber.setPosition(handPosition + offset, relativeTo: nil) }
                        return
                    }
                    for grabber in curtainGrabbers {
                        grabber.setPosition(handPosition + offset, relativeTo: nil)
                        if var grab = grabber.components[ClothGrabComponent.self], !grab.isGrabbing {
                            grab.isGrabbing = true   // 집게가 제자리에 간 다음 순간에 공 범위 안의 천 점들을 고른다
                            grabber.components.set(grab)
                        }
                    }
                }
                .onEnded { _ in
                    grabOffset = nil
                    for grabber in curtainGrabbers {
                        grabber.components[ClothGrabComponent.self]?.isGrabbing = false   // 놓기
                    }
                }
        )
        .task { await handOrbController.run() }
        .task {
            // 손 위치 읽기 시작. 손 추적 권한은 이미 Info.plist에 있다
            _ = await handSession.run(SpatialTrackingSession.Configuration(tracking: [.hand]))
        }
        .onDisappear {
            orbUpdates?.cancel()
            orbUpdates = nil
            orbLevelSource.shutdown()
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
