#import "plantilla.typ": *
#show: presentacion.with(titulo: "LSM-Tree")

// tabla ordenada: pares clave-valor en una fila; "×" es una marca de borrado.
#let tabla(x, y, pares, w: 1.5, color: tinta, marcadas: (:)) = pares.enumerate().map(((i, p)) => {
  let c = marcadas.at(p.at(0), default: if p.at(1) == "×" { rojo } else { color })
  caja(x + i * w, y, w, 0.8, p.at(0) + ":" + p.at(1), color: c, tam: 13pt, radio: 0pt)
})
#let mem = (("b", "9"), ("k", "2"))
#let s2 = (("a", "5"), ("b", "3"), ("f", "×"))
#let s1 = (("b", "1"), ("f", "7"), ("m", "4"))

#let sistema(mm: (:), m2: (:), m1: (:), extra: (), izq: 4.4) = lienzo(12.5, 6.2,
  texto(2.0, 0.4, [memtable], tam: 13pt, peso: "bold"),
  tabla(izq, 0, mem, color: azul, marcadas: mm),
  linea(0, 1.45, 12.3, 1.45, color: gris, trazo: "dashed"),
  texto(11.4, 1.2, [memoria], tam: 11pt, color: gris), texto(11.5, 1.72, [disco], tam: 11pt, color: gris),
  texto(2.0, 2.6, [SSTable 2 (reciente)], tam: 13pt, peso: "bold"),
  tabla(izq, 2.2, s2, marcadas: m2),
  texto(2.0, 4.4, [SSTable 1 (antigua)], tam: 13pt, peso: "bold"),
  tabla(izq, 4.0, s1, marcadas: m1), extra)

#portada[LSM-Tree][_Log-Structured Merge Tree_: nunca modifica lo escrito en disco. Acumula en memoria, vuelca ordenado y fusiona después.][
  #lienzo(18, 5.6,
    caja(7.5, 0, 3, 0.9, "memtable", color: azul, tam: 13pt),
    flecha(9, 0.9, 9, 1.7),
    ..range(3).map(i => caja(6.6 + i * 1.65, 1.7, 1.5, 0.8, "", color: tinta)),
    texto(4.6, 2.1, [nivel 0], tam: 12pt, color: gris),
    flecha(9, 2.5, 9, 3.1),
    caja(5.2, 3.1, 7.6, 0.8, ""), texto(3.6, 3.5, [nivel 1], tam: 12pt, color: gris),
    flecha(9, 3.9, 9, 4.5),
    caja(2.2, 4.5, 13.6, 0.8, ""), texto(1.0, 4.9, [nivel 2], tam: 12pt, color: gris))
]

#lamina[Un B+ escribe disperso; el LSM, de corrido][
  #columnas[
    #rotulo(color: rojo)[B+: cada inserción busca su página]
    #lienzo(10.5, 2.6,
      ..range(8).map(i => caja(i * 1.3, 1.5, 1.2, 0.9, "", color: if i in (1, 4, 6) { rojo } else { tinta })),
      ..(1, 4, 6).map(i => flecha(i * 1.3 + 0.6, 0.3, i * 1.3 + 0.6, 1.45, color: rojo)))
    Cambiar 20 bytes obliga a reescribir una página de 4 u 8 KB, en una posición cualquiera del disco.
  ][
    #rotulo(color: verde)[LSM: juntar muchas y volcarlas seguidas]
    #lienzo(10.5, 2.6,
      ..range(8).map(i => caja(i * 1.3, 1.5, 1.2, 0.9, "", color: if i in (4, 5, 6) { verde } else { tinta })),
      caja(4.4, 0, 4.4, 0.7, "bloque ordenado", color: verde),
      flecha(6.6, 0.7, 6.6, 1.45, color: verde))
    Miles de inserciones salen en una sola escritura continua, mucho más rápida.
  ]
  #v(0.3cm)
  #clave[*El trato.* Se escribe rápido y se ordena después. A cambio, un dato puede estar en varios lugares y leer cuesta más. Todo lo demás del diseño existe para abaratar la lectura.]
]

#lamina[Lo arman estructuras que ya conoces][
  #table(columns: (1.1fr, 2fr, 1.3fr),
    [Pieza], [Qué hace], [Con qué se construye],
    [*Memtable*], [Tabla ordenada en memoria. Recibe todas las escrituras.], [Skip List o Rojo-Negro],
    [*WAL*], [Archivo donde se anota cada operación antes de aplicarla. Permite recuperarse de un corte.], [Archivo de solo agregar],
    [*SSTable*], [Archivo ordenado que nunca se modifica.], [`save_records`],
    [*Índice disperso*], [Posición de una de cada tantas claves del archivo.], [`Vector` + búsqueda binaria],
    [*Filtro*], [Evita abrir archivos donde la clave no está.], [Bloom Filter],
    [*Compactación*], [Fusiona archivos y descarta versiones viejas.], [`MinHeap`])
  #v(0.2cm)
  WAL: _write-ahead log_. SSTable: _sorted string table_.
]

#lamina[Escribir: anotar en el WAL y guardar en memoria][
  #align(center, lienzo(21, 4.6,
    caja(0, 1.7, 3.4, 1.0, "put(b, 9)", tam: 14pt),
    flecha(3.4, 2.0, 6.4, 0.9, color: naranja, grosor: 1.8pt), flecha(3.4, 2.4, 6.4, 3.5, color: azul, grosor: 1.8pt),
    texto(4.5, 0.95, [1], peso: "bold", color: naranja, tam: 15pt), texto(4.5, 3.45, [2], peso: "bold", color: azul, tam: 15pt),
    caja(6.4, 0.4, 7.2, 1.0, "… k:2 | b:9", color: naranja, tam: 14pt),
    texto(17.9, 0.9, [WAL en disco, por orden de llegada], tam: 14pt),
    tabla(6.4, 3.05, mem, color: azul, w: 3.6),
    texto(17.9, 3.45, [memtable, por orden de clave], tam: 14pt)))
  #columnas[
    + Agregar al final del WAL. Si se corta la luz, al reiniciar se vuelve a leer.
    + Insertar en la memtable: $O(log M)$, con M claves en memoria.

    No se lee nada del disco.
  ][
    #clave(color: naranja)[*Eliminar también es escribir.* `del(f)` guarda una marca de borrado, f:×, llamada _tombstone_. El valor antiguo está en un archivo que no se puede modificar; la marca lo tapa.]
  ]
]

#lamina[Volcar: la memtable llena se convierte en SSTable][
  #align(center, lienzo(20, 4.3,
    tabla(0, 1.5, mem, color: azul), texto(1.5, 1.0, [memtable llena], tam: 13pt),
    flecha(3.4, 1.9, 6.2, 1.9, color: verde, grosor: 2pt), texto(4.8, 1.45, [recorrer en orden], tam: 11pt, color: gris),
    tabla(6.6, 1.5, mem, color: verde), texto(8.1, 1.0, [SSTable 3, nueva], tam: 13pt),
    tabla(12.0, 0.2, s2), texto(18.4, 0.6, [SSTable 2], tam: 13pt),
    tabla(12.0, 2.8, s1), texto(18.4, 3.2, [SSTable 1], tam: 13pt)))
  #columnas[
    + La memtable se congela y se abre otra vacía para seguir escribiendo.
    + Se recorre en orden y se escribe de corrido.
    + Junto al archivo se crean su índice disperso y su filtro.
    + Solo entonces se borra el WAL correspondiente.
  ][
    #clave[*Invariante.* Dentro de cada SSTable las claves son únicas y ordenadas. Entre SSTables pueden repetirse: *manda la más reciente*.]
  ]
]

#lamina[Leer: de lo más nuevo a lo más viejo, y parar al encontrar][
  #columnas(ancho: (1.25fr, 1fr), alinear: horizon)[
    #sistema(mm: (b: verde), m2: (f: rojo), m1: (m: verde, b: tenue, f: tenue))
  ][
    #table(columns: (auto, 1fr, auto),
      [Leer], [Recorrido], [Resultado],
      [b], [memtable: b:9], [*9*],
      [f], [memtable no; SSTable 2: f:×], [*no existe*],
      [m], [memtable no; SSTable 2 no; SSTable 1: m:4], [*4*],
      [z], [ninguna], [*no existe*])
  ]
  #v(0.2cm)
  - Los valores en gris (b:1 y f:7) son versiones viejas: siguen en disco, pero nadie llega a verlas.
  - El peor caso es buscar algo que no existe: hay que preguntar en *todas* las tablas.
]

#lamina[Filtro e índice: casi nunca se lee un bloque de más][
  #align(center, lienzo(21.5, 5.3,
    caja(0, 1.9, 2.8, 1.0, "get(m)", tam: 14pt),
    flecha(2.8, 2.4, 4.4, 2.4),
    caja(4.4, 1.7, 3.6, 1.4, "Bloom", color: azul, tam: 15pt),
    flecha(6.2, 3.1, 6.2, 4.2, color: verde), texto(6.2, 4.6, [«no está»: siguiente tabla], tam: 13pt, color: verde),
    flecha(8.0, 2.4, 10.0, 2.4, color: naranja), texto(9.0, 2.0, [quizá], tam: 12pt, color: naranja),
    caja(10.0, 1.2, 3.4, 0.8, "a → 0", tam: 13pt), caja(10.0, 2.0, 3.4, 0.8, "k → 4096", color: naranja, tam: 13pt), caja(10.0, 2.8, 3.4, 0.8, "r → 8192", tam: 13pt),
    texto(11.7, 0.7, [índice disperso], tam: 13pt, peso: "bold"),
    flecha(13.4, 2.4, 15.6, 2.4, color: naranja),
    caja(15.6, 1.2, 4.6, 0.8, "bloque a…j", tam: 13pt), caja(15.6, 2.0, 4.6, 0.8, "bloque k…q", color: naranja, tam: 13pt), caja(15.6, 2.8, 4.6, 0.8, "bloque r…z", tam: 13pt),
    texto(17.9, 0.7, [archivo en disco], tam: 13pt, peso: "bold")))
  - *Filtro* (en memoria): con 1 % de error, 99 de cada 100 tablas que no tienen la clave se descartan sin tocar el disco.
  - *Índice* (en memoria): guarda la primera clave de cada bloque. Como k ≤ m < r, la clave solo puede estar en el segundo.
  - Resultado: normalmente *una sola lectura* de disco por consulta.
]

#lamina[Compactar: fusionar dos tablas ordenadas en una][
  #align(center, lienzo(20, 4.4,
    texto(1.3, 0.6, [SSTable 2], tam: 13pt), tabla(2.8, 0.2, s2, marcadas: (a: verde, b: verde)),
    texto(1.3, 2.6, [SSTable 1], tam: 13pt), tabla(2.8, 2.2, s1, marcadas: (b: tenue, f: tenue, m: verde)),
    flecha(7.6, 0.6, 10.2, 1.4, grosor: 1.8pt), flecha(7.6, 2.6, 10.2, 1.8, grosor: 1.8pt),
    texto(12.8, 0.7, [SSTable nueva], tam: 13pt, peso: "bold"),
    tabla(10.6, 1.2, (("a", "5"), ("b", "3"), ("m", "4")), color: verde)))
  #columnas(ancho: (1fr, 1fr))[
    Es la mezcla de _merge sort_: comparar las primeras claves y tomar la menor.
    - *a*: solo está en una, se copia.
    - *b*: está en ambas, gana la reciente (3).
    - *f*: la reciente es una marca de borrado; desaparecen las dos.
    - *m*: se copia.
  ][
    #clave(color: naranja)[La marca f:× solo puede descartarse si *no queda ninguna tabla más antigua* que pueda contener f. Si se quita antes, el valor viejo reaparece.]

    Con muchas tablas, un `MinHeap` con la primera clave de cada una da la menor en $O(log k)$.
  ]
]

#lamina[Los niveles limitan cuántas tablas hay que mirar][
  #columnas(ancho: (1.1fr, 1fr), alinear: horizon)[
    #lienzo(12, 6.4,
      ..range(4).map(i => caja(3.2 + i * 1.5, 0.3, 1.35, 0.9, "", color: naranja)),
      ..range(4).map(i => caja(3.2 + i * 1.5, 2.6, 1.5, 0.9, "", radio: 0pt)),
      ..range(8).map(i => caja(0.2 + i * 1.45, 4.9, 1.45, 0.9, "", radio: 0pt)),
      flecha(6.1, 1.25, 6.1, 2.5), flecha(6.1, 3.55, 6.1, 4.8),
      texto(1.6, 0.75, [nivel 0], tam: 13pt), texto(1.6, 3.05, [nivel 1], tam: 13pt), texto(1.6, 4.55, [nivel 2], tam: 13pt))
  ][
    - *Nivel 0*: recién volcadas. Sus rangos se solapan, hay que mirarlas todas.
    - *Nivel 1 en adelante*: rangos sin solape. Se mira *una por nivel*.
    - Cada nivel es unas 10 veces mayor que el anterior.

    Al llenarse un nivel, una de sus tablas se fusiona con las que se solapan en el siguiente.
  ]
  #v(0.2cm)
  #clave[Con factor 10 y tablas de 64 MB, cuatro niveles bastan para cientos de gigabytes. Esta política se llama _leveled_; la alternativa _tiered_ fusiona menos y deja más tablas que leer.]
]

#lamina[Nada es gratis: escritura, lectura y espacio][
  #table(columns: (1.5fr, 1.4fr, 1.4fr),
    [], [LSM-Tree], [B+ Tree],
    [Insertar], [Memoria y WAL; la fusión se paga después], [Lee y reescribe la página],
    [Leer una clave], [Varias tablas, con filtros suele bastar una lectura], [Una bajada: $O(log_B n)$],
    [Leer un rango], [Mezclar todas las tablas; el filtro no ayuda], [Bajar una vez y seguir las hojas],
    [Datos repetidos en disco], [Sí, hasta compactar], [No, pero hay páginas a medio llenar],
    [Tiempo de respuesta], [Puede empeorar durante la compactación], [Más parejo])
  #v(0.2cm)
  #columnas[
    *LSM* si se escribe mucho: registros, métricas, mensajes. Lo usan RocksDB, LevelDB y Cassandra.
  ][
    *B+* si se lee mucho o por rangos. Es el índice por defecto de PostgreSQL y MySQL (InnoDB).
  ]
]

#lamina[En tu repositorio: un proyecto que une lo anterior][
  #columnas(ancho: (1.15fr, 1fr))[
    #table(columns: (auto, 1fr),
      [Etapa], [Qué queda funcionando],
      [1], [Memtable con `HashTableOf` (un AVL ordenado) y `put`, `get`, `del`],
      [2], [Volcado a archivo y lectura de lo más nuevo a lo más viejo],
      [3], [Compactación de todas las tablas en una],
      [4], [WAL y recuperación al reiniciar],
      [5], [Bloom Filter e índice disperso],
      [6], [Cambiar el AVL por tu Skip List])
  ][
    - Carpeta: `containers/storage/`.
    - `save_records` escribe «ref valor», con la *clave en segundo lugar*. Para una SSTable conviene un formato propio «clave valor».
    - La marca de borrado: `std::optional` vacío como valor.

    #clave[Cada etapa se puede probar sola. Continúa la sección 5 de `29_ideas_expansion`: la mini base de datos.]
  ]
]

#lamina[Comprueba que lo entendiste][
  + Memtable vacía; SSTable 2 = {c:×}; SSTable 1 = {c:8, d:1}. ¿Qué devuelve `get(c)`? ¿Qué queda al compactar ambas?
  + ¿Por qué el volcado no necesita ordenar los datos?
  + ¿Qué se pierde si se corta la luz justo después de insertar en la memtable?

  #v(0.4cm)
  #line(length: 100%, stroke: 0.5pt + tenue)
  #text(size: 14.5pt)[
    *Respuestas*
    + «No existe»: la marca es más reciente. Al compactar queda {d:1}, porque no hay tablas más antiguas.
    + La memtable ya es una estructura ordenada: basta recorrerla.
    + Nada, si el WAL llegó de verdad al disco (`fsync`) antes de confirmar la escritura. La memtable se reconstruye leyéndolo.
  ]
]
