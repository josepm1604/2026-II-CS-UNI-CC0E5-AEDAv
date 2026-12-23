#import "plantilla.typ": *
#show: presentacion.with(titulo: "KD-Tree")

#let puntos = ((2, 3), (5, 4), (9, 6), (4, 7), (8, 1), (7, 2))
#let nombre(p) = str(p.at(0)) + "," + str(p.at(1))

#let construir(ps, eje: 0) = {
  if ps.len() == 0 { return none }
  let o = ps.sorted(key: p => p.at(eje))
  let m = calc.div-euclid(o.len(), 2)
  (p: o.at(m), eje: eje, izq: construir(o.slice(0, m), eje: 1 - eje), der: construir(o.slice(m + 1), eje: 1 - eje))
}
#let kd = construir(puntos)

#let plano(t: kd, e: 0.82, prof: 9, colores: (:), extra: (), sombras: (), cortes: true) = {
  let (W, H) = (10, 8)
  let X(x) = 0.6 + x * e
  let Y(y) = 0.2 + (H - y) * e
  let partes = (caja(X(0), Y(H), W * e, H * e, "", color: gris, radio: 0pt, fondo: white),)
  for (x0, y0, x1, y1, c) in sombras {
    partes.push(place(top + left, dx: X(x0) * 1cm, dy: Y(y1) * 1cm,
      rect(width: (x1 - x0) * e * 1cm, height: (y1 - y0) * e * 1cm, fill: c.lighten(82%))))
  }
  for i in range(0, 11, step: 2) { partes.push(texto(X(i), Y(0) + 0.3, str(i), tam: 10pt, color: gris)) }
  for i in range(0, 9, step: 2) { partes.push(texto(X(0) - 0.3, Y(i), str(i), tam: 10pt, color: gris)) }
  let cortar(t, x0, y0, x1, y1, d) = {
    if t == none or d >= prof { return () }
    let (x, y) = t.p
    if t.eje == 0 {
      (linea(X(x), Y(y0), X(x), Y(y1), color: azul, grosor: 1.6pt),) + cortar(t.izq, x0, y0, x, y1, d + 1) + cortar(t.der, x, y0, x1, y1, d + 1)
    } else {
      (linea(X(x0), Y(y), X(x1), Y(y), color: naranja, grosor: 1.6pt),) + cortar(t.izq, x0, y0, x1, y, d + 1) + cortar(t.der, x0, y, x1, y1, d + 1)
    }
  }
  if cortes { partes += cortar(t, 0, 0, W, H, 0) }
  let pts(t) = if t == none { () } else { (t.p,) + pts(t.izq) + pts(t.der) }
  for p in pts(t) {
    let c = colores.at(nombre(p), default: tinta)
    partes.push(nodo(X(p.at(0)), Y(p.at(1)), "", r: 0.13, color: c, fondo: c))
    partes.push(texto(X(p.at(0)) + 0.42, Y(p.at(1)) - 0.27, nombre(p), tam: 11pt, color: c, fuente: mono))
  }
  partes += extra.map(f => f(X, Y, e))
  lienzo(X(W) + 0.3, Y(0) + 0.6, partes)
}
#let consulta(x, y, radio) = (X, Y, e) => (
  place(top + left, dx: (X(x) - radio * e) * 1cm, dy: (Y(y) - radio * e) * 1cm,
    circle(radius: radio * e * 1cm, stroke: (paint: rojo, thickness: 1.4pt, dash: "dashed"))),
  nodo(X(x), Y(y), "q", r: 0.2, color: rojo, tam: 10pt))
#let ventana(x0, y0, x1, y1) = (X, Y, e) => place(top + left, dx: X(x0) * 1cm, dy: Y(y1) * 1cm,
  rect(width: (x1 - x0) * e * 1cm, height: (y1 - y0) * e * 1cm, stroke: (paint: verde, thickness: 1.8pt, dash: "dashed")))

#let a-arbol(t, colores) = if t == none { none } else {
  n(nombre(t.p), a-arbol(t.izq, colores), a-arbol(t.der, colores),
    color: colores.at(nombre(t.p), default: if t.eje == 0 { azul } else { naranja }))
}
#let dibujo(t: kd, colores: (:), ..o) = arbol(a-arbol(t, colores), ..(dx: 1.45, dy: 1.55, r: 0.5, tam: 12pt) + o.named())

#portada[KD-Tree][Un árbol binario de búsqueda para puntos: en cada nivel compara una coordenada distinta.][
  #grid(columns: 2, column-gutter: 1.6cm, align: horizon, plano(e: 0.68), dibujo())
]

#lamina[Un `BinaryTree` ordena por una clave; un punto tiene varias][
  #columnas(ancho: (1fr, 1.1fr), alinear: horizon)[
    #plano(cortes: false, extra: (consulta(8.5, 5, 1.12),))
  ][
    *¿Qué punto está más cerca de q?*

    - Ordenar por x no basta: dos puntos con x parecida pueden estar lejos en y.
    - Comparar contra todos cuesta $O(n)$ por consulta.

    #clave[*Idea.* Partir el plano por la mitad en x; cada mitad, por la mitad en y; y así alternando. Buscar es descartar mitades enteras.]
  ]
]

#lamina[Cada nodo es un punto y, a la vez, un corte del plano][
  #columnas(ancho: (1fr, 1fr), alinear: horizon)[
    #plano()
  ][
    #align(center, dibujo())
    - #text(fill: azul)[*Azul*]: corta por x. A la izquierda, las x menores.
    - #text(fill: naranja)[*Naranja*]: corta por y. A la izquierda, las y menores.
    - El eje de un nodo es su profundidad módulo 2; en $k$ dimensiones, módulo $k$.
  ]
]

#lamina[Construir: partir siempre por la mediana][
  #grid(columns: (1fr, 1fr, 1fr), column-gutter: 0.4cm,
    ..range(1, 4).map(d => align(center, plano(e: 0.6, prof: d))))
  #grid(columns: (1fr, 1fr, 1fr), column-gutter: 0.6cm,
    text(size: 14.5pt)[*1.* Ordenados por x: 2, 4, 5, *7*, 8, 9. La mediana (7,2) es la raíz.],
    text(size: 14.5pt)[*2.* Cada mitad por y. Izquierda: 3, *4*, 7 → (5,4). Derecha: 1, *6* → (9,6).],
    text(size: 14.5pt)[*3.* De nuevo por x. Quedan regiones con un solo punto.])
  #v(0.25cm)
  #clave[Con `std::nth_element` la mediana cuesta $O(n)$ por nivel, y hay $log n$ niveles: construir cuesta $O(n log n)$. Con cantidad par se toma la mediana superior.]
]

#lamina[Insertar (3,5): se baja comparando un eje por nivel][
  #let kd2 = (..kd, izq: (..kd.izq, der: (p: (4, 7), eje: 0, izq: (p: (3, 5), eje: 1, izq: none, der: none), der: none)))
  #columnas(ancho: (1fr, 1.05fr), alinear: horizon)[
    #plano(t: kd2, colores: ("3,5": verde))
  ][
    #align(center, dibujo(t: kd2, colores: ("3,5": verde), dy: 1.3, dx: 1.35))
    + (7,2) mira x: 3 < 7, izquierda.
    + (5,4) mira y: 5 ≥ 4, derecha.
    + (4,7) mira x: 3 < 4, izquierda. Libre: se enlaza.
  ]
  #v(0.1cm)
  #clave(color: naranja)[*No hay rotaciones.* Al rotar, un nodo cambiaría de profundidad y por tanto de eje, y sus hijos quedarían mal ubicados. Si se desequilibra, se reconstruye.]
]

#lamina[Buscar en una ventana: entrar solo donde hace falta][
  Puntos con x entre 1 y 6, e y entre 2 y 5:
  #columnas(ancho: (1fr, 1.05fr), alinear: horizon)[
    #plano(sombras: ((7, 0, 10, 8, tinta),), extra: (ventana(1, 2, 6, 5),),
      colores: ("5,4": verde, "2,3": verde, "9,6": gris, "8,1": gris))
  ][
    #align(center, dibujo(colores: ("5,4": verde, "2,3": verde, "9,6": tenue, "8,1": tenue), dy: 1.3))
    + (7,2): toda la ventana está a la izquierda de x = 7. *Se descarta la mitad derecha.*
    + (5,4): está dentro. El corte y = 4 cruza la ventana: ambos lados.
    + (2,3) está dentro; (4,7), no.
  ]
  #text(size: 14pt, fill: gris)[Peor caso en dos dimensiones, con el árbol equilibrado: $O(sqrt(n) + k)$, para k resultados.]
]

#lamina[Vecino más cercano: primero bajar, después dudar][
  #columnas(ancho: (1fr, 1.05fr), alinear: horizon)[
    #plano(extra: (consulta(8.5, 5, 1.118),), sombras: ((0, 0, 7, 8, tinta),), colores: ("9,6": verde, "2,3": gris, "5,4": gris, "4,7": gris))
  ][
    q = (8.5, 5)
    + Bajo hacia el lado de q: (7,2) a distancia 3.35; luego (9,6) a *1.12*; luego (8,1) a 4.03.
    + Al volver a cada nodo pregunto: ¿el círculo cruza su corte?
    + En (7,2) el corte x = 7 está a 1.5, más que 1.12. *Se descarta la mitad izquierda.*

    #clave[Al otro lado de un corte nada puede estar más cerca que el corte mismo.]
  ]
]

#lamina[Si el círculo cruza el corte, hay que mirar el otro lado][
  #columnas(ancho: (1fr, 1.05fr), alinear: horizon)[
    #plano(extra: (consulta(6, 5, 1.414),), colores: ("5,4": verde))
  ][
    q = (6, 5), mejor punto (5,4) a distancia 1.41
    - El corte y = 4 está a 1: visito también (2,3).
    - El corte x = 7 está a 1: visito también la mitad derecha.

    Ninguno mejora el resultado, pero había que comprobarlo: aquí se visitaron los 6 puntos.

    #clave(color: naranja)[*Costo:* $O(log n)$ en promedio y $O(n)$ en el peor caso. Con muchas dimensiones casi siempre se cruzan los cortes y la poda deja de servir.]
  ]
]

#lamina[La poda completa cabe en pocas líneas][
  #columnas(ancho: (1.45fr, 1fr))[
    ```cpp
    void nearest(const Node* node, const Point& q,
                 Index axis, const Node*& best,
                 Coord& best_d2) const {
        if (!node) return;
        const Point& p = node->getValue();
        if (Coord d2 = distance2(p, q); d2 < best_d2) {
            best = node;
            best_d2 = d2;
        }
        Coord gap = q[axis] - p[axis];
        Bool near = gap >= 0;
        Index next = (axis + 1) % Dim;
        nearest(node->m_pChild[near], q, next,
                best, best_d2);
        if (gap * gap < best_d2)
            nearest(node->m_pChild[!near], q, next,
                    best, best_d2);
    }
    ```
  ][
    - `near` es el lado donde cae q. Se visita primero para achicar el círculo cuanto antes.
    - El último `if` es la poda.
    - Se comparan distancias al cuadrado: mismo orden, sin raíces.

    Para los *k* más cercanos, `best` pasa a ser un `MaxHeap` de tamaño k: la raíz es el peor de los elegidos.
  ]
]

#lamina[Eliminar: el reemplazo es el mínimo en el eje del nodo][
  #let kd3 = (p: (8, 1), eje: 0, izq: kd.izq, der: (p: (9, 6), eje: 1, izq: none, der: none))
  #align(center, grid(columns: 3, column-gutter: 0.8cm, align: center + horizon,
    dibujo(colores: ("7,2": rojo, "8,1": verde), dy: 1.35), paso, dibujo(t: kd3, colores: ("8,1": verde), dy: 1.35)))
  #v(0.1cm)
  Eliminar (7,2), que corta por x:
  + En su subárbol derecho busco el punto de menor x: (8,1). Todo lo demás a la derecha tiene x ≥ 8.
  + (8,1) ocupa su lugar, y lo elimino de donde estaba con el mismo método.
  + Si no hubiera subárbol derecho, tomo el mínimo del izquierdo y lo que queda de ese subárbol *pasa a la derecha*.

  #text(size: 14pt, fill: gris)[El mínimo en x puede estar en ambos lados de un nodo que corta por y: buscarlo cuesta hasta $O(sqrt(n))$, no $O(log n)$.]
]

#lamina[KD-Tree o el `RTree` que ya tienes][
  #table(columns: (1.2fr, 1.4fr, 1.4fr),
    [], [KD-Tree], [`RTree`],
    [Guarda], [Puntos], [Rectángulos y puntos],
    [Divide], [El espacio, sin solaparse], [Los datos, en cajas que pueden solaparse],
    [Hijos por nodo], [2], [Hasta `Order`; pensado para páginas de disco],
    [Equilibrio], [Al construir; después se degrada], [Siempre, con divisiones],
    [Lo mejor], [Datos fijos en memoria, vecino más cercano], [Datos que cambian, objetos con área])
  #v(0.3cm)
  #clave[Buen experimento: los mismos puntos y la misma consulta en ambos, contando *nodos visitados*. Tu `RTree` ya tiene `nearest`, `insert_point` y `count` para comparar.]
]

#lamina[En tu repositorio, y para comprobar que lo entendiste][
  #columnas[
    #set text(size: 15pt)
    *Cómo encaja*
    - Archivo: `containers/trees/kdtree.h`.
    - Hereda de `BinaryTreeBase`, no de `BinaryTree`: el comparador cambia con el nivel.
    - Obtiene así dibujo, copia e iteradores.
    - Alias: `KDTreeOf<Coord, Dim>`.
    - El recorrido inorden *no* sale ordenado: `lower_bound` no tiene sentido aquí.

    *Orden:* construir, ventana, vecino más cercano, insertar y, al final, eliminar.
  ][
    #set text(size: 15pt)
    *Preguntas*
    + ¿Qué pasa al insertar puntos ya ordenados por x e y?
    + ¿Dónde va un punto con la misma x que el corte?
    #line(length: 100%, stroke: 0.5pt + tenue)
    #set text(size: 14pt)
    *Respuestas*
    + Degenera en una lista, como un `BinaryTree`. Por eso conviene construir por medianas.
    + Aquí, a la derecha (≥). Lo importante es que insertar, buscar y eliminar usen la misma regla. Ojo: elegir una mediana con valores repetidos puede dejar iguales a la izquierda; hay que moverlos o buscar en ambos lados cuando hay empate.
  ]
]
