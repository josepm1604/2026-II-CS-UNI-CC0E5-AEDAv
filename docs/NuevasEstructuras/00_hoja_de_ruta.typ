#import "plantilla.typ": *
#show: presentacion.with(titulo: "Nuevas estructuras: hoja de ruta")

#portada[Con qué continuar][Siete estructuras avanzadas, elegidas porque cada una parte de algo que el repositorio ya tiene.][
  #lienzo(21, 5.6,
    ..("Listas", "BinaryTree", "Heap y Sheet", "RTree", "BTree", "Sha256").enumerate().map(((i, t)) => caja(i * 3.55, 0, 3.3, 0.9, t, tam: 11pt)),
    ..("Skip List", "Rojo-Negro", "Segment Tree", "KD-Tree", "Radix Tree", "Bloom Filter").enumerate().map(((i, t)) => (
      flecha(i * 3.55 + 1.65, 0.9, i * 3.55 + 1.65, 2.0, color: gris),
      caja(i * 3.55, 2.0, 3.3, 0.9, t, color: azul, tam: 12pt))),
    flecha(1.65, 2.9, 8.0, 4.5, color: naranja), flecha(19.4, 2.9, 13.0, 4.5, color: naranja),
    caja(8.0, 4.4, 5.0, 1.0, "LSM-Tree", color: naranja, tam: 15pt))
]

#lamina[Qué aporta cada una que hoy no tienes][
  #table(columns: (auto, 1fr, 1.7fr, 1.2fr),
    [], [Estructura], [Capacidad nueva], [Parte de],
    [1], [*Skip List*], [Orden sin rotaciones, gracias al azar], [`LinkedList`],
    [2], [*Rojo-Negro*], [Eliminar con 3 rotaciones como máximo], [`BinaryTree`, `AVLTree`],
    [3], [*Segment Tree*], [Sumas o mínimos de un rango que cambia], [`Heap`, `MerkleTree`],
    [4], [*KD-Tree*], [Vecino más cercano en memoria], [`BinaryTree`, `RTree`],
    [5], [*Radix Tree*], [Búsqueda por prefijo y autocompletar], [`BTree`],
    [6], [*Bloom Filter*], [Descartar claves con unos 10 bits cada una], [`Sha256`],
    [7], [*LSM-Tree*], [Guardar en disco con escrituras rápidas], [1, 6 y `MinHeap`])
]

#lamina[Orden sugerido: de lo local a lo que integra todo][
  #table(columns: (auto, auto, auto, 1fr),
    [Estructura], [Dificultad], [Código nuevo], [Lo difícil],
    [Skip List], [Media], [Medio], [Mantener los predecesores de cada nivel],
    [Rojo-Negro], [Alta], [Poco], [Los cuatro casos de eliminación],
    [Segment Tree], [Baja; media con _lazy_], [Poco], [Cuándo bajar los pendientes],
    [KD-Tree], [Media], [Medio], [La poda y la eliminación],
    [Radix Tree], [Media], [Medio], [Dividir y fundir aristas],
    [Bloom Filter], [Baja], [Muy poco], [Elegir m y k; probar algo probabilístico],
    [LSM-Tree], [Alta], [Mucho], [Marcas de borrado y recuperación])
  #v(0.2cm)
  #clave[*Si solo haces una:* Rojo-Negro para lucir lo que ya tienes de árboles, o Segment Tree si buscas el mejor resultado con menos trabajo.]
]

#lamina[¿Qué pregunta necesitas responder?][
  #table(columns: (1.5fr, 1fr, 1.4fr),
    [Pregunta], [Estructura], [Costo],
    [¿Cuál es la clave siguiente a x?], [Skip List, Rojo-Negro], [$O(log n)$],
    [¿Cuánto suman las posiciones de a hasta b?], [Segment Tree], [$O(log n)$],
    [¿Qué punto está más cerca?], [KD-Tree], [$O(log n)$ promedio],
    [¿Qué palabras empiezan con «ca»?], [Radix Tree], [$O(L)$ + resultados],
    [¿Seguro que x no está?], [Bloom Filter], [$O(k)$],
    [¿Cómo guardo millones de escrituras?], [LSM-Tree], [$O(log M)$ en memoria + fusión])
  #v(0.2cm)
  #text(size: 13.5pt, fill: gris)[n: elementos; L: largo de la clave; k: número de hashes; M: claves en memoria.]
]

#lamina[Pasos para integrar cualquiera de ellas][
  #columnas(ancho: (1.2fr, 1fr))[
    + *Traits y concept* en `core/traits.h`: tipos y requisitos.
    + *Clase* en su carpeta de `containers/`, con el mixin de recorrido que le corresponda.
    + *Alias* en `aliases.h`, por ejemplo `SkipListOf<T>`.
    + *Dibujo*: `tree_view()` si es un árbol, o `print(os)` si no.
    + *Demo* en `demos/`, registrada en `Demos.h` y `Demos.cpp`.
    + *Pestaña* en la TUI, al final y solo si aporta.
  ][
    #clave[*Prueba que sirve para casi todas.* Miles de operaciones al azar, con semilla fija, aplicadas a la vez a la estructura nueva y a una simple que ya funcione. Deben coincidir siempre.]

    #clave(color: naranja)[*Y un `validate()`* que revise los invariantes tras cada operación, como el que ya tiene tu `RTree`.]
  ]
]

#lamina[Cómo leerlas, y qué queda para después][
  #columnas[
    *Cada archivo sigue el mismo recorrido*
    + El problema.
    + La idea y su invariante.
    + Las operaciones, dibujadas paso a paso.
    + Costos y comparación.
    + Cómo encaja en el repositorio.
    + Preguntas con respuesta.

    #text(fill: naranja)[*Naranja*]: camino recorrido. #text(fill: verde)[*Verde*]: resultado o dato nuevo. #text(fill: rojo)[*Rojo*]: descartado o eliminado.
  ][
    *Candidatas para una segunda tanda*
    - *Union-Find*: componentes y Kruskal sobre tu `Graph`.
    - *Fenwick Tree*: sumas acumuladas con muy poco código.
    - *Treap*: un BST equilibrado por azar.
    - *Fibonacci Heap*: `decrease-key` en $O(1)$ amortizado, para Dijkstra.
    - *Tabla hash con direccionamiento abierto*: tu `HashTable` actual usa un AVL por dentro.

    #text(size: 13.5pt, fill: gris)[En `02_arbol_rojo_negro` el rojo es el color real del nodo.]
  ]
]
