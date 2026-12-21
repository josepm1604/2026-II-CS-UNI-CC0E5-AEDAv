# BPlusTree, Graph y RTree

Contenido:

1. [La idea](#1-la-idea)
2. [Piezas base: Nodos, Traits, Concepts, Iteradores y Ops](#2-piezas-base-nodos-traits-concepts-iteradores-y-ops)
3. [Clases: herencia y composición](#3-clases-herencia-y-composición)
4. [BPlusTree (resumen)](#4-bplustree-resumen)
5. [Graph (resumen)](#5-graph-resumen)
6. [RTree (resumen)](#6-rtree-resumen)
7. [Persistencia, VTK y concurrencia](#7-persistencia-vtk-y-concurrencia)
8. [Qué cubre cada demo](#8-qué-cubre-cada-demo)

Código en `containers/trees/BPlusTree.h`, `containers/graphs/Graph.h`, `containers/trees/RTree.h` y `containers/core/traits.h`.

---

## 1. La idea

```mermaid
flowchart LR
    AR["<b>Array</b><br/><br/>arreglo contiguo"]
    VE["<b>Vector</b><br/><br/>secuencia de nodos"]
    HT["<b>HashTable</b><br/><br/>clave → valor<br/>(AVL por dentro)"]
    HP["<b>Heap</b><br/><br/>cola de prioridad"]
    BP["<b>BPLUSTREE</b><br/><br/>claves ordenadas<br/>datos solo en hojas enlazadas<br/>búsqueda y rangos"]
    GR["<b>GRAPH</b><br/><br/>vértices + aristas con peso<br/>BFS · DFS · A* · Dijkstra"]
    RT["<b>RTREE</b><br/><br/>rectángulos del plano<br/>ventana · vecino más cercano"]
    VTK["<b>VTK / ParaView</b><br/><br/>graph.vtk · rtree.vtk"]

    AR ==>|"m_entries · m_child"| BP
    AR ==>|"m_entries"| RT
    VE ==>|"m_vertices · m_edges"| GR
    HT ==>|"m_index"| GR
    HP ==>|"cola de A*"| GR
    GR ==>|"write_vtk"| VTK
    RT ==>|"write_vtk"| VTK

    classDef base fill:#455a64,stroke:#263238,color:#ffffff,stroke-width:3px
    classDef bp fill:#2e7d32,stroke:#1b5e20,color:#ffffff,stroke-width:3px
    classDef gr fill:#6a1b9a,stroke:#4a148c,color:#ffffff,stroke-width:3px
    classDef rt fill:#1565c0,stroke:#0d47a1,color:#ffffff,stroke-width:3px
    classDef vtk fill:#ef6c00,stroke:#e65100,color:#ffffff,stroke-width:3px
    class AR,VE,HT,HP base
    class BP bp
    class GR gr
    class RT rt
    class VTK vtk
```

- **BPlusTree** es un árbol B+: los datos `(clave, ref)` viven solo en las **hojas**, que forman una lista doblemente enlazada; los nodos internos solo guían la búsqueda. Un rango es "bajar una vez y caminar a la derecha".
- **Graph** es una **lista de adyacencia** con pesos, hecha con contenedores del proyecto: `Vector` para vértices y aristas, `HashTable` para ir de la clave al índice y `Heap` como cola de A*.
- **RTree** es un **índice espacial**: cada nodo interno guarda el rectángulo que envuelve a su hijo (MBR) y así descarta zonas enteras del plano al buscar.
- Ninguno hereda de `BinaryTreeBase`: los tres guardan su estructura por composición y heredan solo los **Ops** (mutex, `<<`, `>>`, `print_tree`, `save`, `load`).

| | BPlusTree | Graph | RTree |
|---|---|---|---|
| Guarda | `(clave, ref)` | vértices `(clave, x, y, z)` y aristas `(destino, peso)` | `(Rect, ref)` |
| Orden | total, con `Compare` | ninguno | ninguno (los rectángulos se solapan) |
| Repetidos | no (`insert` → `false`) | `add_vertex` / `add_edge` repetidos actualizan | sí |
| Recorrer | iteradores por la cadena de hojas | callbacks: `neighbors`, `bfs`, `dfs` | callbacks: `search`, `each` |
| Consulta estrella | `range(low, high, f)` | `shortest_path(a, b)` | `search(ventana, f)`, `nearest(x, y)` |
| Visualización | `print_tree` | `visualize` → `print` + VTK | `print_tree` + VTK |

---

## 2. Piezas base: Nodos, Traits, Concepts, Iteradores y Ops

### Nodos (`value` y `ref`)

| Contenedor | Nodo | `value` | `ref` | Extra |
|---|---|---|---|---|
| `BPlusTree` (hoja) | `GeneralNode<T, R>` en `BPlusNode::m_entries` | clave | `Ref` | `m_next` / `m_prev` a las hojas vecinas |
| `BPlusTree` (interno) | `GeneralNode<T, R>` | separadora (copia) | `R{}` vacío | `m_child` con `size() + 1` hijos |
| `Graph` | `Vertex` | `key` | — | `x, y, z`, `head`, `tail` (índices de aristas) |
| `Graph` | `Edge` | `to`, `weight` | — | `next` (siguiente del mismo origen), `alive` |
| `RTree` | `RTreeNode::Entry` | `Rect rect` | `ref` (hoja) | `child` (`unique_ptr`, interno) |
| `RTree` (salida) | `GeneralNode<Rect, R>` | rectángulo | `Ref` | lo que devuelve `nearest` y escribe `<<` |

En el Graph los "punteros" son **índices** (`Index = Offset`, `-1` = ninguno) dentro de los `Vector`: copiar el grafo es copiar dos vectores y una tabla.

### Traits y Aliases (`traits.h`, `aliases.h`)

| Alias | Tipo real | Traits por defecto | Piezas |
|---|---|---|---|
| `BPlusTreeOf<T, Cmp = less, Order = 4>` | `BPlusTree<BPlusTreeTraits<T, Cmp, Order>>` | orden ≥ 3 | `Node`, `Storage<E> = Array`, `Page = BPlusNode`, `Forward/BackwardIterator = BPlusIterator` |
| `GraphOf<V, W = Real, Cmp = less>` | `Graph<GraphTraits<V, W, Cmp>>` | `W` aritmético | `Vertex`, `Edge`, `Vertices / Edges = Vector`, `Lookup = HashTable<V, Index>`, `Sequence<U> = Vector` |
| `RTreeOf<Coord = Real, Order = 4>` | `RTree<RTreeTraits<Coord, Order>>` | orden ≥ 4 | `value_type = Rect<Coord>`, `Node`, `Storage<E> = Array`, `Page = RTreeNode` |

### Concepts

```mermaid
flowchart TB
    BIT["<b>BidirectionalContainerTraits</b><br/>value_type · Node · Forward/BackwardIterator"]
    ORD["<b>OrderedTraits</b><br/>Compare (strict_weak_order)"]
    BTT["<b>BPlusTreeTraitsConcept</b><br/>+ ref_type · Index · Page · order #gt;= 3"]
    BPC["<b>BPlusPageConcept</b><br/>insert · remove · search · seek<br/>split_root · shrink_root · reset · swap"]
    GTC["<b>GraphTraitsConcept</b><br/>vertex_type · weight_type aritmético<br/>Vertices · Edges · Index"]
    RTC["<b>RTreeTraitsConcept</b><br/>value_type · ref_type · coord_type aritmético<br/>Node · Index · order #gt;= 4"]
    RNC["<b>RTreeNodeConcept</b><br/>insert → OwnedNode · mbr · grow<br/>reset · swap"]
    SW["<b>StreamWritable / StreamReadable</b><br/>write_stream · read_stream"]

    BP["<b>class BPlusTree</b>"]
    GR["<b>class Graph</b>"]
    RT["<b>class RTree</b>"]

    BIT --> BTT
    ORD --> BTT
    BTT --> BP
    BPC --> BP
    GTC --> GR
    RTC --> RT
    RNC --> RT
    GR -.->|"cumple"| SW
    RT -.->|"cumple"| SW

    classDef c fill:#e3f2fd,stroke:#1565c0,color:#000,stroke-width:2px
    classDef bp fill:#2e7d32,stroke:#1b5e20,color:#fff,stroke-width:3px
    classDef gr fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:3px
    classDef rt fill:#1565c0,stroke:#0d47a1,color:#fff,stroke-width:3px
    class BIT,ORD,BTT,BPC,GTC,RTC,RNC,SW c
    class BP bp
    class GR gr
    class RT rt
```

La demo comprueba con `static_assert` que `BPlusTreeOf<TX>` cumple `OptionalLookup` (`find` / `find_ref` devuelven `optional`), `RangeQueryable` (`lower_bound`, `upper_bound`, `range`) y `NothrowMovable`.

Graph y RTree **no** son contenedores de `(valor, ref)` ordenados, así que los Ops los leen y escriben con `write_stream` / `read_stream` (`StreamWritable` / `StreamReadable`) en vez del formato `[(valor,ref),...]`.

### Iteradores

| Contenedor | Iterador | Guarda | `operator++` |
|---|---|---|---|
| `BPlusTree` | `BPlusIterator<Page, Reverse>` (hereda de `GeneralIterator`) | `(m_leaf, m_index)` | siguiente índice; al acabar la hoja, `next()` (o `prev()` si es inverso) |
| `Graph` | — | — | callbacks `neighbors`, `bfs`, `dfs` |
| `RTree` | — | — | callbacks `search`, `each` |

El iterador del B+ no necesita pila **ni** subir por padres (el B* sí sube por `m_parent`): las hojas ya están enlazadas.

### Ops (`traversalops.h`)

| Mixin | BPlusTree (`SearchTraversalOps`) | Graph / RTree (`SerializableTraversalOps`) |
|---|---|---|
| `LockableOp` (`m_mutex`) | ✔ | ✔ |
| `CallOp`, `RCallOp`, `FirstThatOp`, `RFirstThatOp` | ✔ recorren `begin()` / `rbegin()` | ✘ (no hay iteradores) |
| `PrintableOp` / `ReadableOp` | `<<` / `>>` con `[(valor,ref),...]` | `<<` / `>>` con `write_stream` / `read_stream` |
| `VisualOp` | `print_tree` con `tree_view()` | Graph: `visualize` → `print(os)`; RTree: `print_tree` con `tree_view()` |
| `FileOp` | `save`, `load`, `save_records`, `load_records` | `save`, `load` |
| `ApplyFunctionOp` | ✘: tiene su propio `ApplyFunction` que recalcula separadoras con `refresh()` | ✘ |

---

## 3. Clases: herencia y composición

```mermaid
classDiagram
    direction TB
    class LockableOp {
        #mutex m_mutex
    }
    class SearchTraversalOps {
        +call(f) / FirstThat(pred)
        +print_tree(os)
        +save / load / save_records
    }
    class SerializableTraversalOps {
        +operator_out / operator_in
        +visualize / print_tree
        +save / load
    }

    class BPlusTree~Traits~ {
        -Page m_root
        -Count m_size
        +insert(value, ref) Bool
        +remove(value) Bool
        +find / find_ref / contains
        +lower_bound / upper_bound
        +range(low, high, func) Count
        +ApplyFunction(func)
        +begin / end / rbegin / rend
        +validate() / leaf_count()
    }
    class BPlusNode~Traits~ {
        -Array m_entries
        -Array m_child
        -Bool m_leaf
        -BPlusNode* m_next
        -BPlusNode* m_prev
        +insert(key, ref) BPlusStatus
        +remove(key) BPlusStatus
        +seek(key, after) Position
        +split_root() / shrink_root()
        +relink(previous) / refresh()
    }
    class BPlusIterator~Page_Reverse~ {
        -Page* m_leaf
        -Index m_index
        +operator++()
    }

    class Graph~Traits~ {
        -Vector m_vertices
        -Vector m_edges
        -HashTable m_index
        -Count m_alive
        +add_vertex(key, x, y, z)
        +add_edge(a, b, w, directed)
        +remove_edge(a, b, directed) Bool
        +neighbors / bfs / dfs
        +shortest_path / dijkstra / astar
        +write_vtk(os, path)
    }
    class Vertex {
        +V key
        +Real x, y, z
        +Index head, tail
    }
    class Edge {
        +Index to
        +W weight
        +Index next
        +Bool alive
    }
    class Heap~HeapTraits~ {
        +push(value, ref)
        +pop() Node
    }

    class RTree~Traits~ {
        -Page m_root
        -Count m_size
        +insert(rect, ref)
        +remove(rect, ref) Bool
        +search(window, func) Count
        +nearest(x, y) optional
        +bounds() Rect
        +write_vtk(os, gap)
    }
    class RTreeNode~Traits~ {
        -Array m_entries
        -Index m_capacity
        -Bool m_leaf
        -choose(rect) Count
        -split() OwnedNode
        +insert(rect, ref) OwnedNode
        +grow(sibling)
        +remove(rect, ref, orphans) Bool
        +condense_root()
        +nearest(x, y, best, found)
    }
    class Entry {
        +Rect rect
        +ref_type ref
        +OwnedNode child
    }
    class Rect~Coord~ {
        +minx, miny, maxx, maxy
        +area() / united(o) / enlargement(o)
        +intersects(o) / contains(o)
        +distance2(x, y)
    }

    LockableOp <|-- SearchTraversalOps
    LockableOp <|-- SerializableTraversalOps
    SearchTraversalOps <|-- BPlusTree
    SerializableTraversalOps <|-- Graph
    SerializableTraversalOps <|-- RTree

    BPlusTree *-- BPlusNode : m_root
    BPlusNode o-- BPlusNode : m_child, m_next, m_prev
    BPlusTree ..> BPlusIterator : begin, lower_bound

    Graph *-- Vertex : m_vertices
    Graph *-- Edge : m_edges
    Graph ..> Heap : cola de A*

    RTree *-- RTreeNode : m_root
    RTreeNode *-- Entry : m_entries
    Entry *-- Rect
    Entry o-- RTreeNode : child
```

- En **B+** y **RTree** la raíz es un nodo por valor (`m_root`) y los hijos son `unique_ptr`; el árbol gana un nivel con `split_root()` / `grow()` y lo pierde con `shrink_root()` / `condense_root()`, sin cambiar de objeto raíz.
- En el **B+** los hijos están en un arreglo aparte (`m_child`); en el **RTree** cada hijo vive dentro de su entrada junto con su rectángulo (`Entry.child`).
- Los tres tienen copia profunda (bloqueando a `other`), move `noexcept` y asignación por copy-and-swap.

---

## 4. BPlusTree (resumen)

### El nodo por dentro

```mermaid
flowchart TB
    INT["<b>interno: solo separadoras</b><br/>m_child[0] | <b>30</b> | m_child[1] | <b>60</b> | m_child[2]"]
    subgraph HOJAS["hojas enlazadas: next / prev"]
        direction LR
        L0["m_child[0]<br/>(10,a) | (20,b)"]
        L1["m_child[1]<br/>(30,c) | (40,d) | (50,e)"]
        L2["m_child[2]<br/>(60,f) | (70,g)"]
        L0 <-.-> L1 <-.-> L2
    end
    INT --> HOJAS

    classDef sep fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:2px
    classDef leaf fill:#e8f5e9,stroke:#2e7d32,color:#000,stroke-width:2px
    class INT sep
    class L0,L1,L2 leaf
```

- Para bajar se usa `upper_bound`: una clave igual a la separadora va a la **derecha** (`30` está en `m_child[1]`). En la hoja se usa `lower_bound`.
- Cada nodo tiene entre `min_keys() = orden / 2` y `orden` claves (la raíz puede tener menos). Cada operación devuelve un `BPlusStatus` (`ok`, `overflow`, `underflow`, `duplicate`, `notfound`) y el **padre** se reorganiza.

### Insertar: dividir 1 → 2

| | Hoja | Interno |
|---|---|---|
| Dónde corta | `(size() + 1) / 2` | `size() / 2` |
| La separadora | se **copia**: sigue también en la hoja | se **mueve** al padre |
| Enlaces | el nodo nuevo entra en la cadena `next` / `prev` | se reparten los hijos |

Crecimiento con orden 3:

```mermaid
flowchart LR
    subgraph S1["insert 10, 20, 30"]
        direction TB
        a["10 | 20 | 30"]
    end
    subgraph S2["insert 40 → split_root"]
        direction TB
        b0["30"]
        b1["10 | 20"]
        b2["30 | 40"]
        b0 --> b1
        b0 --> b2
    end
    subgraph S3["insert 50, 60 → split_child(1)"]
        direction TB
        c0["30 | 50"]
        c1["10 | 20"]
        c2["30 | 40"]
        c3["50 | 60"]
        c0 --> c1
        c0 --> c2
        c0 --> c3
    end
    S1 ==> S2 ==> S3

    classDef inner fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:2px
    classDef leaf fill:#e8f5e9,stroke:#2e7d32,color:#000,stroke-width:2px
    class b0,c0 inner
    class a,b1,b2,c1,c2,c3 leaf
```

### Eliminar: pedir prestado o juntar 2 → 1

No hace falta buscar sucesor: la clave siempre está en una hoja. Si un hijo queda en `underflow`, el padre llama a `repair(i)`:

```mermaid
flowchart LR
    U["hijo i con underflow"]
    BL{"¿hermana izquierda<br/>tiene de sobra?"}
    BR{"¿hermana derecha<br/>tiene de sobra?"}
    L["borrow_from_left(i)"]
    R["borrow_from_right(i)"]
    M["merge: junta dos hermanos<br/>el padre pierde una separadora"]
    SH["en la raíz: shrink_root()<br/>raíz vacía → adopta a su único hijo"]

    U --> BL
    BL -->|"sí"| L
    BL -->|"no"| BR
    BR -->|"sí"| R
    BR -->|"no"| M -.-> SH

    style L fill:#b2ebf2,stroke:#00838f,color:#000
    style R fill:#b2ebf2,stroke:#00838f,color:#000
    style M fill:#ef6c00,stroke:#e65100,color:#fff
    style SH fill:#6a1b9a,stroke:#4a148c,color:#fff
```

Ejemplo con orden 3 (`min_keys = 1`), siguiendo al anterior:

```mermaid
flowchart LR
    subgraph E0["remove 30"]
        direction TB
        a0["<b>30</b> | 50"]
        a1["10 | 20"]
        a2["40"]
        a3["50 | 60"]
        a0 --> a1
        a0 --> a2
        a0 --> a3
    end
    subgraph E1["remove 40 → borrow_from_left"]
        direction TB
        b0["<b>20</b> | 50"]
        b1["10"]
        b2["20"]
        b3["50 | 60"]
        b0 --> b1
        b0 --> b2
        b0 --> b3
    end
    subgraph E2["remove 10 → merge"]
        direction TB
        c0["50"]
        c1["20"]
        c2["50 | 60"]
        c0 --> c1
        c0 --> c2
    end
    E0 ==> E1 ==> E2

    classDef inner fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:2px
    classDef leaf fill:#e8f5e9,stroke:#2e7d32,color:#000,stroke-width:2px
    class a0,b0,c0 inner
    class a1,a2,a3,b1,b2,b3,c1,c2 leaf
```

En `E0` la separadora `30` ya no está en ninguna hoja, pero sigue siendo un límite válido para bajar.

### Iterador y `range`

```mermaid
flowchart LR
    BEG["begin()<br/>(first_leaf(), 0)"]
    H1["hoja 1<br/>10 → 20"]
    H2["hoja 2<br/>30 → 40 → 50"]
    H3["hoja 3<br/>60 → 70"]
    END["end()<br/>(nullptr, 0)"]

    BEG --> H1
    H1 ==>|"next()"| H2 ==>|"next()"| H3 ==>|"next() = nullptr"| END
    H3 -.->|"prev()"| H2 -.->|"prev()"| H1

    style BEG fill:#00838f,stroke:#006064,color:#fff
    style END fill:#ffcdd2,stroke:#c62828,color:#000
    style H1 fill:#e8f5e9,stroke:#2e7d32,color:#000
    style H2 fill:#e8f5e9,stroke:#2e7d32,color:#000
    style H3 fill:#e8f5e9,stroke:#2e7d32,color:#000
```

`range(low, high, f)` toma el mutex, hace `seek(high, after = true)` y `seek(low, after = false)` (cada uno baja una vez con `leaf_for`) y llama a `f` caminando por `next` entre las dos posiciones: `O(log n + k)`.

Al **copiar**, los nodos se copian en profundidad y luego `relink(previous)` rehace la cadena `next` / `prev` de izquierda a derecha.

---

## 5. Graph (resumen)

### La lista de adyacencia por dentro

Grafo no dirigido `A – B`, `A – C`: cada arista no dirigida son **dos** dirigidas, y cada una se agrega al final de `m_edges` y se cuelga de su origen con `tail`:

```mermaid
flowchart LR
    subgraph IDX["m_index (HashTable)"]
        direction TB
        kA["A → 0"]
        kB["B → 1"]
        kC["C → 2"]
    end
    subgraph VS["m_vertices"]
        direction TB
        v0["[0] A<br/>head = 0 · tail = 2"]
        v1["[1] B<br/>head = 1 · tail = 1"]
        v2["[2] C<br/>head = 3 · tail = 3"]
    end
    subgraph ES["m_edges"]
        direction TB
        e0["[0] to = B · next = 2"]
        e1["[1] to = A · next = −1"]
        e2["[2] to = C · next = −1"]
        e3["[3] to = A · next = −1"]
    end

    kA --> v0
    kB --> v1
    kC --> v2
    v0 -->|"head"| e0
    e0 -->|"next"| e2
    v1 -->|"head"| e1
    v2 -->|"head"| e3

    classDef idx fill:#e3f2fd,stroke:#1565c0,color:#000,stroke-width:2px
    classDef ver fill:#e1bee7,stroke:#6a1b9a,color:#000,stroke-width:2px
    classDef edg fill:#ffe0b2,stroke:#ef6c00,color:#000,stroke-width:2px
    class kA,kB,kC idx
    class v0,v1,v2 ver
    class e0,e1,e2,e3 edg
```

| Operación | Costo | Cómo |
|---|---|---|
| clave → índice | `O(log V)` | `m_index.find(key)` |
| `add_vertex` | `O(log V)` | `push_back` + `m_index[key] = id`; si existe, solo mueve la posición |
| `add_edge` | `O(grado)` | si `find_edge` la encuentra cambia el peso; si no, `push_back` y enlaza por `tail`. Peso negativo → `invalid_argument` |
| `remove_edge` | `O(grado)` | **perezoso**: `alive = false`, la arista sigue ocupando su lugar |
| `edge_count()` | `O(1)` | `m_alive` cuenta solo las vivas |

### BFS y DFS

Ejemplo de la demo: `A–B`, `A–C`, `B–D`, `C–D`, `D–E` y `F` aislado.

```mermaid
flowchart LR
    A((A)) --- B((B))
    A --- C((C))
    B --- D((D))
    C --- D
    D --- E((E))
    F((F))

    style F fill:#eeeeee,stroke:#9e9e9e,color:#000,stroke-dasharray: 4 4
```

| Recorrido | Estructura | Orden desde `A` | Detalle |
|---|---|---|---|
| `bfs` | `Sequence` usada como **cola** | `A B C D E` | marca `seen` al encolar |
| `dfs` | `Sequence` usada como **pila**, sin recursión | `A B D C E` | invierte los vecinos recién apilados para que salga primero la arista más antigua: mismo orden que la versión recursiva |

### A* y Dijkstra: un solo algoritmo

```mermaid
flowchart LR
    SP["shortest_path(a, b)"] --> EH["EuclideanHeuristic<br/>distancia entre posiciones"]
    DJ["dijkstra(a, b)"] --> ZH["ZeroHeuristic<br/>siempre 0"]
    AS["astar(a, b, h)"] --> UH["heurística del usuario"]
    EH --> CORE["<b>search_path(from, to, h)</b><br/>Heap#lt;Open, OpenLess#gt;"]
    ZH --> CORE
    UH --> CORE

    style CORE fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:3px
```

```mermaid
flowchart TD
    I["best[start] = 0<br/>push(f = h(start, goal), g = 0)"]
    POP["current = pop() (menor f)"]
    OLD{"¿current.g #gt; best[v]?"}
    G{"¿v == goal?"}
    BP["build_path(parent)"]
    NB["para cada arista viva v → w:<br/>g' = g + peso"]
    BET{"¿g' #lt; best[w]?"}
    UPD["best[w] = g' · parent[w] = v<br/>push(f = g' + h(w, goal))"]

    I --> POP --> OLD
    OLD -->|"sí: entrada vieja, se descarta"| POP
    OLD -->|"no"| G
    G -->|"sí"| BP
    G -->|"no"| NB --> BET
    BET -->|"sí"| UPD --> POP
    BET -->|"no"| POP

    style BP fill:#c8e6c9,stroke:#2e7d32,color:#000
    style OLD fill:#fff9c4,stroke:#f9a825,color:#000
```

- El `Heap` no tiene "disminuir prioridad": el vértice se vuelve a insertar con el costo mejor y la entrada vieja se **descarta al sacarla**.
- A* con la heurística euclídea es óptimo si cada peso es al menos la distancia entre sus extremos. Dijkstra da el mismo costo pero expande más vértices (`Path::expanded`).

---

## 6. RTree (resumen)

### La idea: rectángulos que envuelven rectángulos

```mermaid
flowchart TB
    subgraph ROOT["raíz: MBR que envuelve todo"]
        direction LR
        subgraph N1["MBR hoja 1"]
            direction TB
            r0["rect 0"]
            r1["rect 1"]
            r10["rect 10"]
        end
        subgraph N2["MBR hoja 2"]
            direction TB
            r2["rect 2"]
            r3["rect 3"]
        end
    end
    Q["ventana de búsqueda"]
    Q -.->|"toca N1: baja"| N1
    Q -.-x|"no toca N2: poda el subárbol"| N2

    classDef leaf fill:#e8f5e9,stroke:#2e7d32,color:#000,stroke-width:2px
    classDef q fill:#fff9c4,stroke:#f9a825,color:#000,stroke-width:2px
    class r0,r1,r2,r3,r10 leaf
    class Q q
```

- **Invariante**: en un interno, `entry.rect == entry.child->mbr()`. Al volver de cada inserción o eliminación, el padre recalcula el rectángulo del hijo que tocó.
- Los MBR hermanos **pueden solaparse**, así que una búsqueda puede bajar por varios hijos.
- Cada nodo tiene entre `min_fill() = orden / 2` y `orden` entradas; la raíz interna, al menos 2 hijos.

### Insertar: `choose` y `split` cuadrático

```mermaid
flowchart TD
    I["insert(rect, ref)"]
    LF{"¿hoja?"}
    PB["push_back({rect, ref})"]
    CH["choose(rect): el hijo que menos crece<br/>(empate → el de menor área)"]
    REC["child->insert · actualizar su rect<br/>si devolvió hermano → push_back"]
    OV{"¿size() #gt; capacity?"}
    SP["split() (Guttman cuadrático)<br/>devuelve el nodo nuevo al padre"]
    OK["nullptr"]
    GR["en la raíz: grow(hermano)<br/>el árbol gana un nivel"]

    I --> LF
    LF -->|"sí"| PB --> OV
    LF -->|"no"| CH --> REC --> OV
    OV -->|"sí"| SP -.-> GR
    OV -->|"no"| OK

    style SP fill:#6a1b9a,stroke:#4a148c,color:#fff
    style GR fill:#ef6c00,stroke:#e65100,color:#fff
```

`split()`: elige como **semillas** el par que más área desperdicia juntos (`área(a ∪ b) − área(a) − área(b)`) y reparte el resto al grupo que menos crece, forzando que ambos lleguen a `min_fill()`. Ejemplo (orden 4):

```mermaid
flowchart LR
    subgraph ANTES["hoja con 5 entradas"]
        direction TB
        p["[0 0 2 2] · [1 1 3 3] · [8 8 10 10]<br/>[9 5 10 6] · [3 3 4 4]"]
    end
    subgraph DESPUES["semillas [0 0 2 2] y [8 8 10 10]"]
        direction TB
        pa["grupo A<br/>[0 0 2 2] · [1 1 3 3] · [3 3 4 4]"]
        pb["grupo B<br/>[8 8 10 10] · [9 5 10 6]"]
    end
    ANTES ==> DESPUES

    style p fill:#ffcdd2,stroke:#c62828,color:#000
    style pa fill:#e8f5e9,stroke:#2e7d32,color:#000
    style pb fill:#e3f2fd,stroke:#1565c0,color:#000
```

### Eliminar: disolver y reinsertar

No hay orden para pedir prestado a un hermano. Si un nodo queda con menos de `min_fill()`, **se disuelve**: sus entradas de hoja van a `orphans` y se reinsertan desde la raíz.

```mermaid
flowchart LR
    R["remove(rect, ref)<br/>baja por los hijos cuyo rect<br/>contains(rect)"]
    D["borra la entrada en la hoja"]
    U{"¿hijo con menos<br/>de min_fill()?"}
    C["collect(orphans)<br/>quita al hijo"]
    M["actualiza su rect"]
    CR["condense_root()<br/>raíz con 1 hijo → lo adopta"]
    RE["reinserta cada huérfano"]

    R --> D --> U
    U -->|"sí"| C --> CR
    U -->|"no"| M --> CR
    CR --> RE

    style C fill:#ef6c00,stroke:#e65100,color:#fff
    style RE fill:#6a1b9a,stroke:#4a148c,color:#fff
```

### Consultas

| Consulta | Cómo poda | Detalle |
|---|---|---|
| `search(window, f)` | salta toda entrada cuyo rect no `intersects(window)` | `count` y `contains` se arman sobre `search` |
| `nearest(x, y)` | *branch and bound*: ordena los hijos por `distance2` y corta cuando `d >= best` | la distancia a un MBR es una cota inferior de la distancia a lo que contiene |

Los 12 rectángulos de la demo (cada celda unitaria muestra el `ref` que la cubre; `a` = 10, `b` = 11, `*` = solapamiento de 0 y 1):

```text
 9 │ ·  ·  ·  ·  ·  ·  ·  ·  5  5
 8 │ 8  ·  ·  ·  ·  b  ·  ·  5  5
 7 │ ·  ·  4  4  ·  ·  ·  ·  ·  ·
 6 │ ·  ·  4  4  ·  ·  ·  ·  ·  ·
 5 │ ·  ·  ·  ·  ·  2  ·  ·  ·  9
 4 │ ·  ·  ·  ·  ·  ·  ·  ·  ·  ·
 3 │ ·  ·  ·  a  ·  ·  7  ·  ·  ·
 2 │ ·  1  1  ·  ·  ·  ·  3  3  ·
 1 │ 0  *  1  ·  ·  ·  ·  3  3  ·
 0 │ 0  0  ·  ·  6  ·  ·  ·  ·  ·
   └──────────────────────────────
    0  1  2  3  4  5  6  7  8  9
```

La ventana `[0 0 3 3]` devuelve `0`, `1` y `10` (que la toca en la esquina `(3, 3)`: el borde cuenta). El más cercano a `(5.4, 4.8)` es `2`.

---

## 7. Persistencia, VTK y concurrencia

### Formatos de texto

| Contenedor | `<<` escribe | `>>` lee |
|---|---|---|
| BPlusTree | `[(10,1),(20,2),...]` en orden | con `push_back(valor, ref)` = `insert` |
| Graph | `GRAPH <V> <A>`, una línea `(clave,índice) x y z` por vértice y `origen destino peso` por arista | valida índices, claves repetidas y pesos negativos |
| RTree | `RTREE <n>` y una línea `(minx miny maxx maxy,ref)` por entrada | valida rectángulos y cantidad |

En los tres, `>>` carga en un objeto temporal y solo hace `swap` si todo el texto es válido: un texto inválido deja el stream en fallo y el contenedor **sin cambios**.

### VTK

```mermaid
flowchart LR
    GR["Graph::write_vtk(os, &path)"]
    RT["RTree::write_vtk(os, gap)"]
    G1["POINTS: posición de cada vértice<br/>LINES: una por arista<br/>degree · on_path · weight"]
    R1["POLYGONS: un rectángulo por entrada y por nodo<br/>z = nivel × gap<br/>level (0 = entradas, 1 = hojas, …)"]
    F1["graph.vtk"]
    F2["rtree.vtk"]
    PV["ParaView<br/>make view · view_vtk.py"]

    GR --> G1 --> F1 --> PV
    RT --> R1 --> F2 --> PV

    style F1 fill:#ef6c00,stroke:#e65100,color:#fff
    style F2 fill:#ef6c00,stroke:#e65100,color:#fff
    style PV fill:#00838f,stroke:#006064,color:#fff
```

En `graph.vtk`, `on_path = 1` marca los vértices del camino de A*. En `rtree.vtk` cada nivel del árbol se dibuja a otra altura, así se ven los MBR apilados sobre los rectángulos reales.

### Concurrencia

Todos toman `m_mutex` (de `LockableOp`) en sus métodos públicos y devuelven **copias** (`optional`, `Path`, `Rect`), válidas aunque otro hilo modifique después.

| | Con el mutex | Sin el mutex |
|---|---|---|
| BPlusTree | `insert`, `remove`, `find`, `find_ref`, `contains`, `range` (todo el recorrido), `call`, `<<`, `print_tree` | `begin`, `end`, `lower_bound`, `upper_bound`: no usar mientras otro hilo modifica |
| Graph | todo, incluidos `bfs`, `dfs`, `neighbors` y la búsqueda de caminos completa | — |
| RTree | todo, incluido `search` completo y `nearest` | `write_vtk` solo bloquea para sacar los niveles |

`swap` usa `scoped_lock` de los dos mutex; la copia bloquea a `other`.

---

## 8. Qué cubre cada demo

| Comando | Qué prueba |
|---|---|
| `./main bplus` | pruebas genéricas de contenedor (`<<`, `>>`, recorridos, `print_tree`, `ApplyFunction`) |
| | orden 3 con claves `1..20`: `validate()` tras cada `insert` y `remove`, duplicado rechazado, `print_tree` |
| | `TestBPlusRange`: `lower_bound` / `upper_bound` para cada valor de `-2` a `4505`, `range(100, 130)` |
| | `TestBPlusRandom<3, 4, 7>`: 20 000 operaciones contra `std::map`, recorrido directo e inverso |
| | `TestBPlusPersistence`: texto, archivo, registros, copia, move, texto inválido y `static_assert` de concepts |
| | `TestBPlusRace`: 50 000 inserciones en varios hilos, `insert` disputado (un ganador por clave), escritores con lectores |
| `./main graph` | `TestGraphTraversals`: BFS `ABCDE`, DFS `ABDCE`, `degree`, `weight`, `remove_edge`, excepciones |
| | `TestGraphAStar`: rejilla 15×15 con un muro (A* = costo de Dijkstra, expandiendo menos); 60 vértices contra Floyd-Warshall |
| | `TestGraphPersistence`: texto y archivo con claves como `"a, (b)"`, 9 textos inválidos |
| | `TestGraphRace`: hilos que agregan aristas mientras otros buscan caminos y hacen BFS |
| | escribe `graph.vtk` con el camino de A* |
| `./main rtree` | 12 rectángulos con orden 4: `print_tree`, ventana `[0 0 3 3]` → 3, `nearest(5.4, 4.8)` → 2 |
| | `TestRTreeRandom<4, 5, 9>`: 2000 inserciones y eliminaciones, ventanas y `nearest` contra búsqueda lineal |
| | `TestRTreePersistence`: 500 rectángulos + un punto, archivo, vacío, copia, move, 8 textos inválidos |
| | `TestRTreeRace`: 10 000 inserciones en hilos y lectores con `count` y `nearest` |
| | escribe `rtree.vtk` (400 rectángulos, orden 5) |
| `./main files` | `TestFileRoundTrip<BPlusTreeOf<TX>>` y `load_records` del B+ |
| `./main tui` | pestañas **BPlusTree** (insertar, eliminar, buscar, rango), **RTree** (insertar, eliminar por id, ventana, más cercano) y **Graph** (vértices, aristas, BFS, DFS, A*) |
| `make view` | corre `./main graph rtree` y abre `graph.vtk` y `rtree.vtk` lado a lado en ParaView con `view_vtk.py` |
