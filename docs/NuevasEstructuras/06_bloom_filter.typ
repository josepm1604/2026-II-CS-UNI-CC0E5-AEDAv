#import "plantilla.typ": *
#show: presentacion.with(titulo: "Bloom Filter")

#let pos = (ana: (2, 7, 11), luis: (4, 7, 13), eva: (1, 11, 14), pedro: (4, 9, 13), sara: (2, 4, 14))
#let bits(..claves) = claves.pos().map(c => pos.at(c)).flatten().dedup()

// arriba: claves dibujadas con sus flechas; prueba: colorea según el bit leído.
#let filtro(puestos, arriba: (), prueba: false, w: 1.35, contadores: none) = {
  let y = if arriba.len() > 0 { 2.3 } else { 0 }
  let partes = ()
  for i in range(16) {
    let on = i in puestos
    let v = if contadores == none { if on { "1" } else { "0" } } else { str(contadores.at(i)) }
    partes.push(caja(i * w, y, w, 0.95, v, tam: 15pt, color: if on { azul } else { tinta }, radio: 0pt))
    partes.push(texto((i + 0.5) * w, y + 1.25, str(i), tam: 11pt, color: gris))
  }
  let paso-x = 16 * w / (arriba.len() + 1)
  for (j, c) in arriba.enumerate() {
    let x = (j + 1) * paso-x
    for p in pos.at(c) {
      let col = if not prueba { naranja } else if p in puestos { verde } else { rojo }
      partes.push(flecha(x, 0.75, (p + 0.5) * w, y - 0.05, color: col, grosor: 1.6pt))
    }
    partes.push(caja(x - 1.1, 0, 2.2, 0.75, c, color: tinta, tam: 14pt))
  }
  lienzo(16 * w + 0.05, y + 1.6, partes)
}

#portada[Bloom Filter][Responde «no está» con certeza o «quizá está» con un error pequeño, usando unos 10 bits por elemento.][
  #filtro(bits("ana", "luis", "eva"), arriba: ("ana", "luis", "eva"))
]

#lamina[A veces basta con descartar rápido][
  #columnas[
    Consultar si una clave existe puede ser caro: leer de disco, llamar a otro servidor, recorrer un índice.

    Si la mayoría de las consultas son por claves que *no existen*, conviene un portero barato delante.

    #clave[Un millón de claves con 1 % de error ocupan *1.2 MB*, sin importar si cada clave mide 10 bytes o 10 KB.]
  ][
    #align(center, lienzo(10.2, 6.9,
      caja(3.1, 0, 4, 0.9, "¿existe x?", tam: 13pt),
      flecha(5.1, 0.9, 5.1, 1.9),
      caja(2.6, 1.9, 5, 1.1, "Bloom Filter", color: azul, tam: 15pt),
      flecha(3.4, 3.0, 1.9, 4.6, color: verde), flecha(6.8, 3.0, 8.0, 4.6, color: naranja),
      texto(1.4, 3.6, [no está], color: verde, tam: 14pt, peso: "bold"),
      texto(8.9, 3.6, [quizá], color: naranja, tam: 14pt, peso: "bold"),
      caja(0.2, 4.6, 3.4, 1.0, "responder ya", color: verde, tam: 13pt),
      caja(5.8, 4.6, 4.4, 1.0, "buscar en disco", color: naranja, tam: 12pt)))
  ]
]

#lamina[La estructura entera es una fila de bits][
  #align(center, filtro(()))
  #v(0.2cm)
  #columnas[
    - *m* bits, al inicio todos en 0. Aquí m = 16.
    - *k* funciones hash, cada una da una posición entre 0 y m − 1. Aquí k = 3.
    - No se guarda ninguna clave.
  ][
    #clave[Solo hay dos operaciones:
      - *Insertar*: poner en 1 las k posiciones.
      - *Consultar*: mirar esas k posiciones.

      Ambas cuestan $O(k)$, sin depender de n.]
  ]
  #text(size: 14pt, fill: gris)[Las posiciones de los ejemplos se eligieron a mano para que se vean las colisiones; una función hash real las daría.]
]

#lamina[Insertar: encender k bits][
  #rotulo[Insertar «ana» → 2, 7, 11]
  #align(center, filtro(bits("ana"), arriba: ("ana",)))
  #rotulo[Insertar «luis» → 4, 7, 13]
  #align(center, filtro(bits("ana", "luis"), arriba: ("luis",)))
  #v(0.1cm)
  El bit 7 ya estaba en 1 por «ana» y se queda en 1: *los bits se comparten*. Ahí está el ahorro de memoria, y también el origen del error.
]

#lamina[Consultar «pedro»: un solo 0 lo descarta][
  El filtro contiene ana, luis y eva. ¿Está «pedro»? → 4, 9, 13
  #align(center, filtro(bits("ana", "luis", "eva"), arriba: ("pedro",), prueba: true))
  #v(0.2cm)
  #columnas[
    El bit 9 está en 0. Si «pedro» se hubiera insertado, ese bit estaría en 1, porque ningún bit se apaga.

    Conclusión segura: *no está*.
  ][
    #clave(color: verde)[*Nunca hay falsos negativos.* Si el filtro dice que no, es que no.

    Además se puede parar en el primer 0.]
  ]
]

#lamina[Consultar «sara»: todos en 1, y nunca se insertó][
  ¿Está «sara»? → 2, 4, 14
  #align(center, filtro(bits("ana", "luis", "eva"), arriba: ("sara",), prueba: true))
  #v(0.2cm)
  #columnas[
    - El bit 2 lo encendió «ana».
    - El bit 4 lo encendió «luis».
    - El bit 14 lo encendió «eva».

    El filtro responde «quizá», y se equivoca: es un *falso positivo*.
  ][
    #clave(color: naranja)[Un falso positivo no da una respuesta final errónea: solo cuesta *una búsqueda innecesaria* en la estructura real, que es la que decide.]
  ]
]

#lamina[Cuántos hashes usar: ni pocos ni demasiados][
  #columnas(ancho: (1.2fr, 1fr))[
    #let error(k) = calc.pow(1 - calc.exp(-k / 10), k) * 100
    #let (w, alto) = (0.95, 5.6)
    #lienzo(12.6, 7,
      ..range(1, 13).map(k => {
        let h = error(k) / 9.6 * alto
        let c = if k == 7 { verde } else { tenue }
        (caja((k - 1) * w + 0.6, alto + 0.4 - h, w - 0.2, h, "", color: c, fondo: if k == 7 { verde } else { tenue }, radio: 0pt),
          texto((k - 0.6) * w + 0.6, alto + 0.15 - h, str(calc.round(error(k), digits: 1)), tam: 10pt),
          texto((k - 0.6) * w + 0.6, alto + 0.7, str(k), tam: 11pt, color: gris))
      }),
      texto(6.2, alto + 1.2, [k, número de hashes], tam: 12pt, color: gris),
      texto(6.6, 0.3, [Falsos positivos (%) con 10 bits por elemento], tam: 13pt, peso: "bold"))
  ][
    - Pocos hashes: cada consulta mira pocos bits y es fácil acertar por azar.
    - Demasiados: el filtro se llena de unos.

    Con n elementos y m bits:

    $ p approx (1 - e^(-k n \/ m))^k $
    $ k_"óptimo" = m/n ln 2 $

    En el óptimo, *la mitad de los bits* está en 1.
  ]
]

#lamina[Se dimensiona al revés: del error deseado a los bits][
  $ m/n = (ln (1\/p)) / (ln 2)^2 $
  #let fila(p, t) = {
    let b = calc.ln(1 / p) / calc.pow(calc.ln(2), 2)
    (t, [#calc.round(b, digits: 1)], [#calc.round(b * calc.ln(2))], [#calc.round(b * 1000000 / 8 / 1000000, digits: 2) MB])
  }
  #table(columns: (1fr, 1fr, 1fr, 1.3fr),
    [Error aceptado], [Bits por elemento], [Hashes], [Con un millón de claves],
    ..fila(0.1, [10 %]), ..fila(0.01, [1 %]), ..fila(0.001, [0.1 %]), ..fila(0.0001, [0.01 %]))
  #v(0.2cm)
  - Cada reducción del error a la décima parte cuesta unos 4.8 bits más por elemento.
  - Hay que estimar n *antes* de crear el filtro. Si se insertan muchos más, el error se dispara.
  - No se puede agrandar: no guarda las claves para volver a calcular sus posiciones.
]

#lamina[No se puede eliminar, salvo que los bits cuenten][
  Apagar los bits de «ana» (2, 7, 11) dejaría en 0 el bit 7, que también es de «luis», y el 11, que también es de «eva». Aparecerían *falsos negativos*.

  *Counting Bloom Filter*: cada casilla es un contador pequeño.
  #let cuenta(..cs) = range(16).map(i => cs.pos().filter(c => i in pos.at(c)).len())


  #rotulo[Con ana, luis y eva]
  #align(center, filtro(bits("ana", "luis", "eva"), contadores: cuenta("ana", "luis", "eva")))
  #rotulo[Tras eliminar ana: se resta 1 en 2, 7 y 11]
  #align(center, filtro(bits("luis", "eva"), contadores: cuenta("luis", "eva")))

  Con contadores de 4 bits ocupa cuatro veces más. Y solo se debe eliminar lo que de verdad se insertó.
]

#lamina[Un hash largo rinde por k hashes][
  #columnas(ancho: (1.35fr, 1fr))[
    ```cpp
    void insert(std::string_view key) {
        auto [h1, h2] = split(Sha256::hash(key));
        for (Count i = 0; i < m_hashes; ++i)
            set_bit((h1 + i * h2) % m_bits);
    }

    Bool maybe_contains(std::string_view key) const {
        auto [h1, h2] = split(Sha256::hash(key));
        for (Count i = 0; i < m_hashes; ++i)
            if (!get_bit((h1 + i * h2) % m_bits))
                return false;
        return true;
    }
    ```
  ][
    - `split` toma dos enteros de 64 bits de los 32 bytes del digest.
    - Las demás posiciones se obtienen con $h_1 + i dot h_2$, y la tasa de error casi no cambia.
    - Conviene forzar $h_2$ impar: con $h_2 = 0$ las k posiciones serían la misma.

    #clave[Tu `Sha256` ya sirve para empezar. Es más lento de lo necesario: en producción se usan xxHash o MurmurHash.]
  ]
]

#lamina[Dónde encaja y dónde no][
  #table(columns: (1.3fr, 1fr, 1fr, 1fr),
    [], [Bloom], [Counting Bloom], [Conjunto exacto],
    [Falsos positivos], [Sí, ajustables], [Sí, ajustables], [No],
    [Falsos negativos], [No], [No, si se usa bien], [No],
    [Eliminar], [No], [Sí], [Sí],
    [Listar las claves], [No], [No], [Sí],
    [Bits por elemento, 1 %], [unos 10], [unos 40], [La clave y sus punteros])
  #v(0.2cm)
  #columnas[
    *En tu repositorio*
    - `containers/hashing/bloomfilter.h`.
    - Bits en `ArrayOf<std::uint64_t>`.
    - Sin iteradores: no hay elementos que recorrer.
  ][
    *Usos reales*
    - Evitar lecturas de disco en bases de datos como Cassandra, RocksDB y HBase.
    - Unir dos filtros de igual m, k y hashes es un OR bit a bit.
  ]
]

#lamina[Comprueba que lo entendiste][
  + El filtro contiene ana, luis y eva. Una clave cae en 1, 7 y 13. ¿Qué responde? ¿Y si cae en 0, 7 y 13?
  + ¿Qué responde un filtro con todos sus bits en 1?
  + ¿Cómo medirías si tu implementación cumple el error prometido?

  #v(0.4cm)
  #line(length: 100%, stroke: 0.5pt + tenue)
  #text(size: 14.5pt)[
    *Respuestas*
    + 1, 7 y 13 están en 1: «quizá». El bit 0 está en 0: «no está».
    + «Quizá» a todo. Deja de ser útil, pero nunca miente con un «no».
    + Insertando n claves y consultando muchas que seguro no están: la fracción de «quizá» debe acercarse a p. Y todas las insertadas deben dar «quizá», sin excepción.
  ]
]
