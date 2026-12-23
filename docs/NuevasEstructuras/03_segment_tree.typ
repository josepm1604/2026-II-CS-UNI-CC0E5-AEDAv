#import "plantilla.typ": *
#show: presentacion.with(titulo: "Segment Tree")

#let datos = (2, 1, 5, 3, 4, 6, 2, 7)
#let suma(a, b, v: datos) = v.slice(a, b + 1).sum()

// colores, valores y pendientes se indexan por "a-b", el intervalo del nodo.
#let barras(v: datos, colores: (:), valores: (:), pendientes: (:), w: 1.95, h: 0.95, hueco: 0.35, indices: true, desde: 0) = {
  let partes = ()
  for nivel in range(4) {
    let largo = calc.div-euclid(8, calc.pow(2, nivel))
    let y = nivel * (h + hueco)
    for i in range(calc.pow(2, nivel)) {
      let (a, b) = (i * largo, (i + 1) * largo - 1)
      let id = str(a) + "-" + str(b)
      let c = colores.at(id, default: tinta)
      partes.push(caja(a * w + 0.06, y, largo * w - 0.12, h, str(valores.at(id, default: suma(a, b, v: v))), color: c, tam: 14pt))
      if id in pendientes {
        partes.push(texto((b + 1) * w - 0.65, y + 0.25, "+" + str(pendientes.at(id)), tam: 11pt, color: naranja, peso: "bold"))
      }
    }
  }
  if indices { for i in range(8) { partes.push(texto((i + 0.5) * w, 4 * (h + hueco) - 0.05, str(i), tam: 11pt, color: gris)) } }
  lienzo(8 * w, 4 * (h + hueco) + 0.3, partes)
}

#portada[Segment Tree][Responde «¿cuánto suma este rango?» en $O(log n)$, aunque los datos cambien todo el tiempo.][
  #barras(colores: ("2-3": verde, "4-5": verde, "6-6": verde), indices: false)
]

#lamina[Sumar rangos y actualizar: lo simple falla en algo][
  #align(center, lienzo(14.4, 1.3, datos.enumerate().map(((i, d)) => (
    caja(i * 1.8, 0, 1.8, 0.8, str(d), color: if i >= 2 and i <= 6 { verde } else { tinta }, tam: 14pt),
    texto(i * 1.8 + 0.9, 1.1, str(i), tam: 11pt, color: gris)))))
  #align(center)[suma(2, 6) = 5 + 3 + 4 + 6 + 2 = *20*]
  #v(0.2cm)
  #table(columns: (1.5fr, 1fr, 1fr, 1.6fr),
    [Estructura], [Consultar rango], [Cambiar un valor], [Problema],
    [`Vector`], [$O(n)$], [$O(1)$], [Recorre todo el rango],
    [Sumas acumuladas], [$O(1)$], [$O(n)$], [Un cambio invalida lo que sigue],
    [*Segment Tree*], [$O(log n)$], [$O(log n)$], [Usa más memoria])
  #v(0.2cm)
  #clave[*Idea.* Guardar por adelantado la suma de bloques de tamaño 1, 2, 4, 8… y armar cualquier rango con unos pocos.]
]

#lamina[Cada nodo resume un intervalo; sus hijos lo parten en dos][
  #align(center, barras(colores: ("4-7": azul, "4-5": azul, "6-7": azul)))
  #columnas[
    - Las hojas son los elementos.
    - Un nodo interno combina a sus dos hijos: 19 = 10 + 9.
    - La raíz resume todo el arreglo.
  ][
    #clave[*Invariante.* El valor de cada nodo es siempre la combinación de sus dos hijos.]
  ]
]

#lamina[Se guarda en un arreglo, igual que tu `Heap`][
  #let orden = (30, 11, 19, 3, 8, 10, 9) + datos
  #align(center, lienzo(21, 1.6, orden.enumerate().map(((i, d)) => (
    caja(i * 1.4, 0, 1.4, 0.85, str(d), color: if i == 2 { naranja } else if i in (5, 6) { azul } else { tinta }, tam: 13pt),
    texto(i * 1.4 + 0.7, 1.15, str(i + 1), tam: 11pt, color: gris)))))
  #columnas[
    - Raíz en la posición 1; la 0 queda libre.
    - Hijos del nodo $i$: posiciones $2i$ y $2i + 1$.
    - Ejemplo: el nodo 3 (valor 19) tiene hijos en 6 y 7 (10 y 9). Tu `Heap` empieza en 0, por eso ahí son $2i+1$ y $2i+2$.
    - Con $n$ potencia de 2 se usan $2n$ casillas. En general, reservar $4n$ siempre alcanza.
  ][
    ```cpp
    void build(Index node, Index lo, Index hi) {
        if (lo == hi) {
            m_data[node] = m_source[lo];
            return;
        }
        Index mid = (lo + hi) / 2;
        build(2 * node, lo, mid);
        build(2 * node + 1, mid + 1, hi);
        pull(node);
    }
    ```
    `pull` combina los dos hijos. Costo total: $O(n)$.
  ]
]

#lamina[Consultar (2, 6): tres bloques cubren cinco elementos][
  #align(center, barras(colores: ("0-7": naranja, "0-3": naranja, "4-7": naranja, "6-7": naranja,
    "2-3": verde, "4-5": verde, "6-6": verde, "0-1": rojo, "7-7": rojo)))
  #columnas(ancho: (1fr, 1fr))[
    En cada nodo hay tres posibilidades:
    - #text(fill: verde)[*Dentro* del rango]: se toma su valor.
    - #text(fill: rojo)[*Fuera* del rango]: se ignora.
    - #text(fill: naranja)[*Parcial*]: se pregunta a ambos hijos.
  ][
    #clave(color: verde)[8 + 10 + 2 = *20*]

    En cada nivel solo pueden ser parciales los nodos que contienen un extremo del rango: *dos como máximo*. De ahí sale $O(log n)$.
  ]
]

#lamina[Actualizar un elemento repara solo su camino a la raíz][
  Cambiar la posición 3 de 3 a 9:
  #let nuevo = (2, 1, 5, 9, 4, 6, 2, 7)
  #align(center, barras(v: nuevo, colores: ("3-3": verde, "2-3": naranja, "0-3": naranja, "0-7": naranja)))
  #columnas[
    + Bajar hasta la hoja y cambiarla.
    + Al volver, recalcular cada padre: 14 = 5 + 9, 17 = 3 + 14, 36 = 17 + 19.
  ][
    Un camino tiene $log_2 n$ nodos por encima de la hoja. Con un millón de elementos se recalculan 20.
  ]
]

#lamina[Actualizar un rango: dejar el trabajo anotado (_lazy_)][
  Sumar 3 a todas las posiciones de 0 a 5, sin tocar las seis hojas:
  #align(center, barras(valores: ("0-3": 23, "4-5": 16, "4-7": 25, "0-7": 48),
    pendientes: ("0-3": 3, "4-5": 3),
    colores: ("0-3": verde, "4-5": verde, "4-7": naranja, "0-7": naranja)))
  #columnas[
    - Se detiene en los bloques completos y corrige su suma: 11 + 3 × 4 = 23, 10 + 3 × 2 = 16.
    - Anota el *+3 pendiente* para sus hijos.
  ][
    #clave(color: naranja)[Lo que está debajo de un pendiente está desactualizado, pero nadie lo ha leído todavía. Se corrige cuando haga falta.]
  ]
]

#lamina[El pendiente baja solo cuando alguien pasa por ahí][
  Consultar (2, 3) después de la actualización anterior:
  #align(center, barras(valores: ("0-3": 23, "4-5": 16, "4-7": 25, "0-7": 48, "0-1": 9, "2-3": 14),
    pendientes: ("0-1": 3, "2-3": 3, "4-5": 3),
    colores: ("0-3": naranja, "0-7": naranja, "2-3": verde, "0-1": azul)))
  #columnas(ancho: (1fr, 1.15fr))[
    - Al cruzar (0, 3), su +3 pasa a ambos hijos: 3 + 6 = 9 y 8 + 6 = 14.
    - (2, 3) está dentro del rango: respuesta *14*. Las hojas siguen sin tocarse.
  ][
    ```cpp
    void push(Index node, Index lo, Index hi) {
        Index mid = (lo + hi) / 2;
        apply(2 * node, mid - lo + 1, m_lazy[node]);
        apply(2 * node + 1, hi - mid, m_lazy[node]);
        m_lazy[node] = 0;
    }
    ```
  ]
]

#lamina[Sirve para cualquier operación asociativa con neutro][
  #columnas(ancho: (1.2fr, 1fr))[
    #table(columns: (1fr, 1fr, 1.4fr),
      [Combinar], [Neutro], [Responde],
      [suma], [0], [Total del rango],
      [mínimo], [+∞], [Menor del rango],
      [máximo], [−∞], [Mayor del rango],
      [mcd], [0], [Divisor común del rango],
      [producto], [1], [Producto del rango])
  ][
    #clave[Asociativa: $(a ∘ b) ∘ c = a ∘ (b ∘ c)$. Así da igual cómo se agrupen los bloques. No hace falta que sea conmutativa si se combina siempre de izquierda a derecha.]

    Es el mismo papel que cumple `Hasher::combine` en tu `MerkleTree`: ahí el resumen de los hijos es un hash.
  ]
  #v(0.2cm)
  *Promedio* no es asociativo. Se resuelve guardando el par (suma, cantidad) y dividiendo al final.
]

#lamina[Cuándo usarlo, y cuándo basta algo más simple][
  #table(columns: (1.5fr, 1.1fr, 1.1fr, 1.1fr),
    [], [Segment Tree], [Fenwick], [Sparse Table],
    [Construir], [$O(n)$], [$O(n)$], [$O(n log n)$],
    [Consultar rango], [$O(log n)$], [$O(log n)$], [$O(1)$ para mín. o máx.],
    [Cambiar un valor], [$O(log n)$], [$O(log n)$], [No admite],
    [Cambiar un rango], [Sí, con _lazy_], [Limitado], [No admite],
    [Memoria], [2n a 4n], [n], [$n log n$])
  #v(0.3cm)
  - Datos que no cambian y consultas de mínimo: *Sparse Table*.
  - Solo sumas y cambios de un elemento: *Fenwick*, con menos código.
  - Rangos en ambas operaciones, u operaciones distintas de la suma: *Segment Tree*.
]

#lamina[En tu repositorio: la operación entra por los traits][
  #columnas(ancho: (1.3fr, 1fr))[
    ```cpp
    template <typename T> struct SumMonoid {
        static constexpr T identity{};
        static T combine(const T& a, const T& b) {
            return a + b;
        }
    };

    T query(Index node, Index lo, Index hi,
            Index from, Index to) {
        if (to < lo || hi < from)
            return Monoid::identity;
        if (from <= lo && hi <= to)
            return m_data[node];
        push(node, lo, hi);
        Index mid = (lo + hi) / 2;
        return Monoid::combine(
            query(2 * node, lo, mid, from, to),
            query(2 * node + 1, mid + 1, hi,
                  from, to));
    }
    ```
  ][
    #set text(size: 15pt)
    - Archivo: `containers/trees/segmenttree.h`.
    - Almacén: `ArrayOf<T>`.
    - Dibujo: `tree_view()` como `BinaryTreeView`, con el índice como `Handle`.

    #clave[*Uso directo.* Hoy `SUMA(A1:A1000)` en tu `Sheet` expande el rango celda por celda. Si las celdas guardan números, un Segment Tree por columna lo resolvería en unos 20 pasos.]

    *Primero* sin _lazy_; agrégalo cuando la versión simple pase las pruebas.
  ]
]

#lamina[Comprueba que lo entendiste][
  + En el arreglo original, ¿qué bloques cubren la consulta (1, 4) y cuánto suma?
  + ¿Por qué `query` llama a `push` antes de bajar, pero no cuando el nodo está completamente dentro?
  + ¿Cómo probarías la estructura completa con pocas líneas?

  #v(0.4cm)
  #line(length: 100%, stroke: 0.5pt + tenue)
  #text(size: 14.5pt)[
    *Respuestas*
    + (1, 1) = 1, (2, 3) = 8 y (4, 4) = 4. Suma 13.
    + El valor de un nodo ya incluye su propio pendiente. Solo sus hijos están desactualizados, y solo importan si se van a leer.
    + Comparando miles de operaciones al azar contra un `Vector` recorrido con un bucle: ambos deben dar siempre lo mismo.
  ]
]
