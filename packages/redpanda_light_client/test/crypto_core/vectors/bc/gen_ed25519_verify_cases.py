#!/usr/bin/env python3
"""Writes the cases of ed25519-verify-bc.json without verdicts. Standard library only.

Usage: python3 -I gen_ed25519_verify_cases.py <out.json>

Ed25519Verdicts.java adds the verdicts (see README.md). Every value is derived
from a fixed seed, so two runs write the same bytes.

Curve: -x^2 + y^2 = 1 + d x^2 y^2 over GF(p), group order 8 L (RFC 8032).
T is a point whose order divides 8; "mixed order" is a multiple of the base
point plus such a T other than the neutral element.
"""
import hashlib
import sys

p = 2**255 - 19
L = 2**252 + 27742317777372353535851937790883648493
d = -121665 * pow(121666, -1, p) % p
SQRT_M1 = pow(2, (p - 1) // 4, p)
O = (0, 1, 1, 0)  # extended coordinates


def add(P, Q):
    X1, Y1, Z1, T1 = P
    X2, Y2, Z2, T2 = Q
    a = (Y1 - X1) * (Y2 - X2) % p
    b = (Y1 + X1) * (Y2 + X2) % p
    c = 2 * d * T1 * T2 % p
    z = 2 * Z1 * Z2 % p
    e, f, g, h = b - a, z - c, z + c, b + a
    return e * f % p, g * h % p, f * g % p, e * h % p


def mul(n, P):
    R = O
    while n:
        if n & 1:
            R = add(R, P)
        P = add(P, P)
        n >>= 1
    return R


def affine(P):
    zi = pow(P[2], -1, p)
    return P[0] * zi % p, P[1] * zi % p


def point(x, y):
    return x % p, y % p, 1, x * y % p


def neg(P):
    return -P[0] % p, P[1], P[2], -P[3] % p


def same(P, Q):
    return affine(P) == affine(Q)


def recover_x(y, sign):
    """x with the given low bit for y mod p, or None. For x = 0 the sign is ignored."""
    x2 = (y * y - 1) * pow(d * y * y + 1, -1, p) % p
    x = pow(x2, (p + 3) // 8, p)
    if (x * x - x2) % p:
        x = x * SQRT_M1 % p
    if (x * x - x2) % p:
        return None
    if x and x & 1 != sign:
        x = p - x
    return x


def raw(y, sign):
    return (y | sign << 255).to_bytes(32, "little")


def enc(P):
    x, y = affine(P)
    return raw(y, x & 1)


def le(b):
    return int.from_bytes(b, "little")


def le32(n):
    return n.to_bytes(32, "little")


counter = 0


def rand(n):
    """n bytes of a fixed stream."""
    global counter
    out = b""
    while len(out) < n:
        out += hashlib.sha512(b"ed25519-verify-bc/%d" % counter).digest()
        counter += 1
    return out[:n]


def scalar():
    return le(rand(64)) % L


def message():
    return rand(4)


def challenge(R, A, msg):
    return le(hashlib.sha512(R + A + msg).digest()) % L


gy = 4 * pow(5, -1, p) % p
B = point(recover_x(gy, 0), gy)
assert same(mul(L, B), O)


def torsion_generator():
    y = 2
    while True:
        x = recover_x(y, 0)
        if x is not None:
            T = mul(L, point(x, y))
            if not same(mul(4, T), O):
                return T
        y += 1


T8 = torsion_generator()
TORSION = [mul(i, T8) for i in range(8)]  # TORSION[0] neutral, TORSION[4] order 2
assert len({enc(T) for T in TORSION}) == 8

cases = []


def case(kind, A, msg, sig):
    assert len(A) == 32 and len(sig) == 64
    cases.append((kind, A, msg, sig))


class Key:
    """An RFC 8032 key pair from a seed."""

    def __init__(self):
        h = hashlib.sha512(rand(32)).digest()
        self.a = (le(h[:32]) & ((1 << 254) - 8)) | 1 << 254
        self.prefix = h[32:]
        self.point = mul(self.a, B)
        self.public = enc(self.point)

    def sign(self, msg):
        r = le(hashlib.sha512(self.prefix + msg).digest()) % L
        R = enc(mul(r, B))
        return R + le32((r + challenge(R, self.public, msg) * self.a) % L)


def signed(R, A, a, r, msg):
    """R as sent, S = r + k a for the k of exactly these bytes."""
    return R + le32((r + challenge(R, A, msg) * a) % L)


def flip(data, bit):
    out = bytearray(data)
    out[bit // 8] ^= 1 << (bit % 8)
    return bytes(out)


def random_bit(length):
    return le(rand(4)) % (8 * length)


keys = [Key() for _ in range(40)]

# --- honest signatures, also around the block boundaries of SHA-512 ----------
for i in range(600):
    key = keys[i % len(keys)] if i % 3 else Key()
    msg = message()
    case("honest", key.public, msg, key.sign(msg))
for length in (0, 1, 46, 47, 48, 49, 63, 64, 65, 174, 175, 176, 177, 191, 192, 193,
               303, 304, 1000):
    key = Key()
    msg = rand(length)
    sig = key.sign(msg)
    case("honest", key.public, msg, sig)
    if length:
        case("altered message", key.public, flip(msg, 8 * length - 1), sig)

# --- one bit flipped ---------------------------------------------------------
for part in ("message", "R", "S", "A"):
    for i in range(280):
        key = keys[i % len(keys)]
        msg = message()
        sig = key.sign(msg)
        A = key.public
        if part == "message":
            msg = flip(msg, random_bit(len(msg)))
        elif part == "R":
            sig = flip(sig[:32], random_bit(32)) + sig[32:]
        elif part == "S":
            sig = sig[:32] + flip(sig[32:], random_bit(32))
        else:
            A = flip(A, random_bit(32))
        case("altered " + part, A, msg, sig)

# --- S -----------------------------------------------------------------------
for i in range(120):
    key = keys[i % len(keys)]
    msg = message()
    sig = key.sign(msg)
    for n in (1, 2) if i % 2 else (1,):
        case("S not reduced", key.public, msg, sig[:32] + le32(le(sig[32:]) + n * L))
for i in range(12):
    key = keys[i]
    msg = message()
    sig = key.sign(msg)
    for kind, S in (("S = 0", 0), ("S = L-1", L - 1), ("S = L", L),
                    ("high bits of S set", le(sig[32:]) | 1 << 255),
                    ("high bits of S set", le(sig[32:]) | 7 << 253),
                    ("S not reduced", le(sig[32:]) + 15 * L)):
        case(kind, key.public, msg, sig[:32] + le32(S))

# --- A with an order dividing 8: [8] of the equation holds by construction ---
for T in TORSION:
    for i in range(16):
        r = scalar()
        R = enc(add(mul(r, B), TORSION[i % 8]))
        case("small-order A", enc(T), message(), R + le32(r))

# --- y >= p, both signs ------------------------------------------------------
NON_CANONICAL = [raw(y, s) for y in range(p, 2**255) for s in (0, 1)]


def lax(encoded):
    """The point a decoder without any check of the encoding would read."""
    y = (le(encoded) & (1 << 255) - 1) % p
    x = recover_x(y, le(encoded) >> 255)
    return None if x is None else point(x, y)


def small(P):
    return P is not None and same(mul(8, P), O)


for A in NON_CANONICAL:
    for i in range(8 if small(lax(A)) else 2):
        r = scalar()
        case("non-canonical A", A, message(), enc(mul(r, B)) + le32(r))

# R with y >= p, S = k a
for R in NON_CANONICAL:
    for i in range(8 if small(lax(R)) else 2):
        key = keys[i]
        msg = message()
        case("non-canonical R", key.public, msg, signed(R, key.public, key.a, 0, msg))

# --- x = 0 with the sign bit set ---------------------------------------------
X0_SIGNED = [raw(1, 1), raw(p - 1, 1), raw(p + 1, 1)]
for encoded in X0_SIGNED:
    for i in range(10):
        r = scalar()
        case("x = 0 with sign bit, A", encoded, message(), enc(mul(r, B)) + le32(r))
        key = keys[i]
        msg = message()
        case("x = 0 with sign bit, R", key.public, msg,
             signed(encoded, key.public, key.a, 0, msg))

# --- R with an order dividing 8 ----------------------------------------------
for T in TORSION:
    for i in range(24):
        key = keys[i]
        msg = message()
        sig = signed(enc(T), key.public, key.a, 0, msg)
        if i % 4 == 3:
            sig = sig[:32] + le32((le(sig[32:]) + 1) % L)
        case("small-order R", key.public, msg, sig)


# --- mixed order -------------------------------------------------------------
def mixed(kind, torsion_a, torsion_r, i):
    """A = aB + Ta, R = rB + Tr, S = r + k a (every fourth one off by one)."""
    a, r = scalar(), scalar()
    Ta, Tr = TORSION[torsion_a], TORSION[torsion_r]
    A = enc(add(mul(a, B), Ta))
    R = enc(add(mul(r, B), Tr))
    msg = message()
    sig = signed(R, A, a, r, msg)
    if i % 4 == 3:
        sig = sig[:32] + le32((le(sig[32:]) + 1) % L)
    case(kind, A, msg, sig)


for j in range(1, 8):
    for i in range(32):
        mixed("mixed-order A", j, 0, i)
    for i in range(32):
        mixed("mixed-order R", 0, j, i)
    for k in range(1, 8):
        for i in range(4):
            mixed("mixed-order A and R", j, k, i)

# mixed-order A where the equation also holds without the factor 8
for j in range(1, 8):
    for i in range(12):
        a, r = scalar(), scalar()
        A = enc(add(mul(a, B), TORSION[j]))
        while True:
            msg = message()
            Tr = TORSION[le(rand(1)) % 8]
            R = enc(add(mul(r, B), Tr))
            if same(add(Tr, mul(challenge(R, A, msg), TORSION[j])), O):
                break
        case("mixed-order A, equation holds without cofactor", A, msg,
             signed(R, A, a, r, msg))

# --- R replaced by a point related to the right one --------------------------
for i in range(60):
    key = keys[i % len(keys)]
    r = scalar()
    right = mul(r, B)
    x, y = affine(right)
    for kind, other in (
        ("negated R (same y, other x)", point(-x, y)),
        ("R with the same x, other y", point(x, -y)),
    ):
        msg = message()
        case(kind, key.public, msg, signed(enc(other), key.public, key.a, r, msg))
    for j in range(1, 8) if i < 24 else ():
        other = enc(add(right, TORSION[j]))
        msg = message()
        sig = signed(enc(right), key.public, key.a, r, msg)
        # S made for the right R, then R replaced
        case("R plus torsion, S of the original R", key.public, msg, other + sig[32:])

# --- random bytes and points off the curve -----------------------------------
for i in range(120):
    case("random bytes", rand(32), message(), rand(64))
for i in range(80):
    key = keys[i % len(keys)]
    msg = message()
    sig = key.sign(msg)
    S = le32(scalar())
    case("random bytes", rand(32), msg, sig)
    case("random bytes", key.public, msg, rand(32) + S)
    case("random bytes", key.public, msg, sig[:32] + S)


def off_curve():
    while True:
        encoded = rand(32)
        y = le(encoded) & (1 << 255) - 1
        if y < p and recover_x(y, 0) is None:
            return encoded


for i in range(60):
    key = keys[i % len(keys)]
    msg = message()
    sig = key.sign(msg)
    case("A not on the curve", off_curve(), msg, sig)
    case("R not on the curve", key.public, msg, off_curve() + sig[32:])

with open(sys.argv[1], "w", newline="\n") as out:
    out.write('{"producer": "java-bc-1.85", "cases": [\n')
    out.write(",\n".join(
        '{"kind":"%s","pk":"%s","msg":"%s","sig":"%s"}'
        % (kind, A.hex(), msg.hex(), sig.hex())
        for kind, A, msg, sig in cases))
    out.write("\n]}\n")
print(len(cases), "cases")
