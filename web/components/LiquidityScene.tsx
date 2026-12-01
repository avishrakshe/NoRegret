"use client";

import { Edges, Html, RoundedBox } from "@react-three/drei";
import { Canvas, useFrame } from "@react-three/fiber";
import { useRef, useState } from "react";
import * as THREE from "three";

export type Slab = { id: number; label: string; lo: number; hi: number; weight: number; color: string; share: number };

const SPAN = 7; // world units across the visible price window
const WINDOW = 4200; // ticks either side of the price

/** A 3D "liquidity landscape": one lane per curator, its range as a glowing slab, height = capital density. */
export default function LiquidityScene({ slabs, spotTick }: { slabs: Slab[]; spotTick: number }) {
  return (
    <Canvas
      dpr={[1, 1.75]}
      camera={{ position: [0.4, 6.4, 9.4], fov: 36 }}
      gl={{ antialias: true, alpha: true }}
      style={{ background: "transparent" }}
    >
      <ambientLight intensity={0.55} />
      <directionalLight position={[4, 8, 5]} intensity={1.4} />
      <pointLight position={[0, 3, 2]} intensity={14} color="#c6f432" distance={10} />
      <Rig>
        <Floor />
        {slabs.map((s, i) => (
          <Bar key={s.id} slab={s} lane={i} lanes={slabs.length} spotTick={spotTick} />
        ))}
        <PricePlane lanes={slabs.length} />
      </Rig>
    </Canvas>
  );
}

/** Gentle idle sway + pointer parallax. */
function Rig({ children }: { children: React.ReactNode }) {
  const g = useRef<THREE.Group>(null);
  useFrame((state, dt) => {
    if (!g.current) return;
    const t = state.clock.elapsedTime;
    const targetY = state.pointer.x * 0.3 + Math.sin(t * 0.18) * 0.12 - 0.42;
    const targetX = -state.pointer.y * 0.08 + 0.05;
    g.current.rotation.y = THREE.MathUtils.damp(g.current.rotation.y, targetY, 2.5, dt);
    g.current.rotation.x = THREE.MathUtils.damp(g.current.rotation.x, targetX, 2.5, dt);
  });
  return <group ref={g}>{children}</group>;
}

function Floor() {
  const lines = [];
  for (let i = -10; i <= 10; i++) {
    const x = (i / 10) * (SPAN / 2);
    lines.push(
      <mesh key={`v${i}`} position={[x, -0.001, 0]} rotation={[-Math.PI / 2, 0, 0]}>
        <planeGeometry args={[0.008, 5]} />
        <meshBasicMaterial color="#efe9dc" transparent opacity={i === 0 ? 0 : 0.08} />
      </mesh>,
    );
  }
  return (
    <group>
      <mesh rotation={[-Math.PI / 2, 0, 0]} position={[0, -0.01, 0]}>
        <planeGeometry args={[SPAN + 2.6, 5.2]} />
        <meshStandardMaterial color="#0d0d14" roughness={0.9} metalness={0.1} transparent opacity={0.9} />
      </mesh>
      {lines}
    </group>
  );
}

function Bar({ slab, lane, lanes, spotTick }: { slab: Slab; lane: number; lanes: number; spotTick: number }) {
  const ref = useRef<THREE.Group>(null);
  const [hover, setHover] = useState(false);
  const x = (t: number) => (THREE.MathUtils.clamp(t - spotTick, -WINDOW, WINDOW) / WINDOW) * (SPAN / 2);
  const x0 = x(slab.lo);
  const x1 = x(slab.hi);
  const width = Math.max(0.06, x1 - x0);
  const height = 0.25 + slab.weight * 2.6;
  const depth = Math.min(0.62, 3.6 / Math.max(lanes, 1));
  const z = (lane - (lanes - 1) / 2) * (depth + 0.42);
  useFrame((_, dt) => {
    if (!ref.current) return;
    const s = ref.current.scale;
    s.y = THREE.MathUtils.damp(s.y, hover ? 1.08 : 1, 6, dt);
  });
  return (
    <group ref={ref} position={[(x0 + x1) / 2, 0, z]}>
      <RoundedBox
        args={[width, height, depth]}
        radius={0.04}
        position={[0, height / 2, 0]}
        onPointerOver={(e) => {
          e.stopPropagation();
          setHover(true);
        }}
        onPointerOut={() => setHover(false)}
      >
        <meshPhysicalMaterial
          color={slab.color}
          emissive={slab.color}
          emissiveIntensity={hover ? 0.75 : 0.35}
          roughness={0.25}
          metalness={0.1}
          clearcoat={1}
          transparent
          opacity={0.82}
        />
        <Edges color="#efe9dc" threshold={20} />
      </RoundedBox>
      {hover && (
      <Html position={[Math.min(0, SPAN / 2 - 0.6 - (x0 + x1) / 2), height + 0.3, 0]} center distanceFactor={9} zIndexRange={[20, 0]}>
        <div
          className={`pointer-events-none whitespace-nowrap rounded-full border px-2.5 py-0.5 font-mono text-[10px] transition ${hover ? "border-white/40 bg-black/90 text-[#efe9dc]" : "border-white/10 bg-black/60 text-[#efe9dc]/80"}`}
        >
          <span style={{ color: slab.color }}>●</span> {hover ? slab.label : slab.label.split(" ")[0]} · {(slab.share * 100).toFixed(0)}%
          {hover && <span className="text-[#a8a294]"> of capital</span>}
        </div>
      </Html>
      )}
    </group>
  );
}

function PricePlane({ lanes }: { lanes: number }) {
  const m = useRef<THREE.MeshBasicMaterial>(null);
  useFrame((state) => {
    if (m.current) m.current.opacity = 0.06 + Math.sin(state.clock.elapsedTime * 2) * 0.03;
  });
  const d = Math.max(lanes, 1) * 1.05 + 0.6;
  return (
    <group>
      <mesh position={[0, 1.3, 0]} rotation={[0, Math.PI / 2, 0]}>
        <planeGeometry args={[d, 2.6]} />
        <meshBasicMaterial ref={m} color="#c6f432" transparent opacity={0.06} side={THREE.DoubleSide} depthWrite={false} />
      </mesh>
      <mesh position={[0, 0.005, 0]}>
        <boxGeometry args={[0.03, 0.01, d]} />
        <meshBasicMaterial color="#c6f432" />
      </mesh>
      <Html position={[0, 2.85, 0]} center distanceFactor={9}>
        <div className="pointer-events-none whitespace-nowrap font-mono text-[11px] tracking-[0.2em] text-[#c6f432]">PRICE NOW</div>
      </Html>
    </group>
  );
}
