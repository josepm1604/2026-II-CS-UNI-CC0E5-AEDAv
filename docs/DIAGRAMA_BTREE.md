# BTree (árbol B*): Traits, Concepts, Página, Iteradores y Ops

Contenido:

1. [La idea](#1-la-idea)
2. [Piezas base: Nodo, Traits, Concepts, Iteradores y Ops](#2-piezas-base-nodo-traits-concepts-iteradores-y-ops)
3. [Clases: herencia y composición](#3-clases-herencia-y-composición)
4. [La página por dentro](#4-la-página-por-dentro)
5. [Insertar: redistribuir o dividir 2 → 3](#5-insertar-redistribuir-o-dividir-2--3)
6. [Eliminar: sucesor, redistribuir o juntar 3 → 2](#6-eliminar-sucesor-redistribuir-o-juntar-3--2)
7. [Iteradores sin pila: `BTreeTraversalPolicy`](#7-iteradores-sin-pila-btreetraversalpolicy)
8. [Búsqueda, rangos y concurrencia](#8-búsqueda-rangos-y-concurrencia)
9. [Qué cubre la demo](#9-qué-cubre-la-demo)

Código en `containers/trees/BTree.h`, `containers/trees/BTreePage.h`, `containers/lists/array.h` y `containers/core/traits.h`.

---

## 1. La idea

```mermaid
flowchart LR
    TR["<b>BTreeTraits</b><br/><br/>T · Compare · Order · R<br/>Node · Index · Storage · Page · Iterator"]
    AR["<b>Array</b><br/><br/>arreglo contiguo sin mutex<br/>claves y subpáginas"]
    PG["<b>BTreePage</b><br/><br/>todo el algoritmo B*<br/>insert · remove · search · seek"]
    BT["<b>BTree</b><br/><br/>fachada pública<br/>raíz + tamaño + mutex"]
    IT["<b>BTreeIterator</b><br/><br/>(página, índice)<br/>sube por m_parent"]
    OPS["<b>FullTraversalOps</b><br/>+ <b>TreeOrderOps</b><br/><br/>call · FirstThat · #lt;#lt; · #gt;#gt; · print_tree<br/>InOrder · PreOrder · PostOrder"]

    TR ==>|"Storage#lt;E#gt;"| AR
    TR ==>|"Page"| PG
    TR ==>|"Iterator#lt;P, O, R#gt;"| IT
    AR ==>|"m_keys · m_pages"| PG
    PG ==>|"m_root (composición)"| BT
    IT ==>|"begin · end · recorridos"| BT
    OPS ==>|"hereda"| BT

    classDef tr fill:#455a64,stroke:#263238,color:#ffffff,stroke-width:3px
    classDef ar fill:#ef6c00,stroke:#e65100,color:#ffffff,stroke-width:3px
    classDef pg fill:#2e7d32,stroke:#1b5e20,color:#ffffff,stroke-width:3px
    classDef bt fill:#6a1b9a,stroke:#4a148c,color:#ffffff,stroke-width:3px
    classDef it fill:#00838f,stroke:#006064,color:#ffffff,stroke-width:3px
    classDef ops fill:#ad1457,stroke:#880e4f,color:#ffffff,stroke-width:3px
    class TR tr
    class AR ar
    class PG pg
    class BT bt
    class IT it
    class OPS ops
```

- **BTree** no hereda de `BinaryTreeBase`: una página tiene hasta `orden + 1` hijos, no 2. Guarda una `BTreePage` raíz por valor (`m_root`) y le reenvía el trabajo.
- **BTreePage** hace todo el algoritmo de forma recursiva y devuelve un `BTreeStatus` (`ok`, `overflow`, `underflow`, `duplicate`, `notfound`) para que la página **padre** se reorganice.
- Es un **B\***: las páginas quedan llenas al menos en **2/3**; al desbordarse se **dividen 2 en 3** y al vaciarse se **juntan 3 en 2**.
- La raíz es especial: admite `2 · orden + 1` claves (le caben dos páginas llenas y la clave que las separa).

---

## 2. Piezas base: Nodo, Traits, Concepts, Iteradores y Ops

### Nodo (`value` y `ref`)

| Contenedor | Nodo | `value` | `ref` | Dónde vive |
|---|---|---|---|---|
| `BTree<Traits>` | `GeneralNode<T, R>` | clave | `Ref` (`long long`) | por valor dentro de `m_keys` de la página |
| `BTreePage` | — | `Array<Node>` de `maxKeys + 1` | `Array<unique_ptr<BTreePage>>` de `maxKeys + 2` | una celda extra para el desborde temporal |

A diferencia del AVL, el nodo **no tiene punteros**: el enlace a los hijos está en `m_pages` y el enlace al padre en `m_parent` de la página.

### Traits y Aliases (`traits.h`, `aliases.h`)

| Miembro de `BTreeTraits<T, Cmp, Order, R>` | Tipo real | Para qué |
|---|---|---|
| `value_type` / `ref_type` / `Compare` | `T` / `R` / `Cmp` | clave, dato asociado y orden |
| `Node` | `GeneralNode<T, R>` | par (clave, ref) con `<<` / `>>` |
| `Index` | `Offset` (`ptrdiff_t`, con signo) | posiciones; se consultan vecinas `pos - 1` y `pos + 1` |
| `Storage<E>` | `Array<ArrayTraits<E>>` | arreglo de claves y de subpáginas |
| `Page` | `BTreePage<BTreeTraits>` | página que se pasa a `BTree` |
| `Iterator<P, O, Rev>` | `BTreeIterator<P, O, Rev>` | iterador sobre página constante o no |
| `ForwardIterator` / `BackwardIterator` | `Iterator<Page>` / `Iterator<Page, InOrder, true>` | `begin` / `rbegin` |
| `ConstForwardIterator` / `ConstBackwardIterator` | `Iterator<const Page, …>` | `lower_bound`, `upper_bound`, recorridos |
| `order` | `Order` (por defecto `3`) | máximo de claves por página no raíz |

| Alias | Tipo real |
|---|---|
| `BTreeOf<T, Cmp = less, Order = 3>` | `BTree<BTreeTraits<T, Cmp, Order>>` |
| `ArrayOf<T>` | `Array<ArrayTraits<T>>` |

### Concepts

```mermaid
flowchart TB
    BCT["<b>BasicContainerTraits</b><br/>value_type · Node · ForwardIterator"]
    BIT["<b>BidirectionalContainerTraits</b><br/>+ BackwardIterator"]
    ORD["<b>OrderedTraits</b><br/>+ Compare"]
    CMP["<b>ComparatorFor#lt;Cmp, T#gt;</b><br/>std::strict_weak_order"]
    BTT["<b>BTreeTraitsConcept</b><br/>+ ref_type · Index · Page<br/>order #gt;= 3"]
    BPC["<b>BTreePageConcept#lt;P#gt;</b><br/>insert · remove · search · seek<br/>size · height · order · root_capacity<br/>split_root · reset · swap · P(n, n) · P(copia)"]
    ATC["<b>ArrayTraitsConcept</b><br/>value_type · ForwardIterator<br/>ConstForwardIterator"]
    BTREE["<b>class BTree</b><br/>requires BTreeTraitsConcept #amp;#amp;<br/>BTreePageConcept#lt;Traits::Page#gt;"]
    ARR["<b>class Array</b>"]

    BCT --> BIT --> BTT
    BCT --> ORD --> BTT
    CMP --> ORD
    BTT --> BTREE
    BPC --> BTREE
    ATC --> ARR

    classDef c fill:#e3f2fd,stroke:#1565c0,color:#000,stroke-width:2px
    classDef k fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:3px
    class BCT,BIT,ORD,CMP,BTT,BPC,ATC c
    class BTREE,ARR k
```

Concepts que la demo comprueba con `static_assert` sobre `BTreeOf<TX>`:

| Concept | Exige | Lo cumple con |
|---|---|---|
| `OptionalLookup` | `find` → `optional<value_type>`, `find_ref` → `optional<ref_type>` | copias válidas aunque otro hilo modifique el árbol |
| `RangeQueryable` | `lower_bound`, `upper_bound`, `range(low, high, f)` | `seek(key, after)` de la página |
| `NothrowMovable` | move y swap `noexcept` | `BTree(BTree&&)` + copy-and-swap |
| `BTreePageConcept` | la interfaz de la página | `BTreePage<BTreeTraits<TX>>` |

### Ops (`traversalops.h`, `binarytreeiterator.h`)

| Mixin | Aporta | Cómo lo usa `BTree` |
|---|---|---|
| `LockableOp` | `m_mutex` (`mutable std::mutex`) | todos los métodos públicos toman el mutex |
| `CallOp` / `RCallOp` | `call(f)` en orden / en reversa | recorren `begin()` / `rbegin()` |
| `FirstThatOp` / `RFirstThatOp` | primer nodo que cumple un predicado | ídem |
| `ApplyFunctionOp` | modifica cada clave con el iterador no constante | no debe alterar el orden relativo |
| `PrintableOp` / `ReadableOp` | `<<` / `>>` | `>>` usa `push_back(value, ref)` = `insert` |
| `VisualOp` / `FileOp` | `print_tree`, guardar en archivo | usa `tree_view()` → `BTree::View` |
| `TreeOrderOps` | `InOrder()`, `PreOrder()`, `PostOrder()` y sus `Reverse…` | llama a `traversal<Order, Reverse>()` (privado, `friend`) |

`FullTraversalOps = TraversalOps<CallOp, RCallOp, FirstThatOp, RFirstThatOp, ApplyFunctionOp, PrintableOp, ReadableOp, VisualOp, FileOp>` y `TraversalOps<...>` hereda además de `LockableOp`.

---

## 3. Clases: herencia y composición

```mermaid
classDiagram
    direction TB
    class LockableOp {
        #mutex m_mutex
    }
    class FullTraversalOps {
        +call(f)
        +FirstThat(pred)
        +ApplyFunction(f)
        +print_tree(os)
        +operator_out(os)
        +operator_in(is)
    }
    class TreeOrderOps {
        +InOrder()
        +PreOrder()
        +PostOrder()
        +ReverseInOrder()
        +ReversePreOrder()
        +ReversePostOrder()
    }
    class BTree~Traits_Ops~ {
        -Page m_root
        -Count m_size
        -internal_insert(value, ref, unique) Bool
        -find_node(value) Node*
        -traversal() TreeTraversal
        -root_capacity(order) Index$
        +insert(value, ref)
        +try_insert(value, ref) Bool
        +push_back(value, ref)
        +remove(value) Bool
        +find(value) optional
        +find_ref(value) optional
        +contains(value) Bool
        +lower_bound(value) ConstForwardIterator
        +upper_bound(value) ConstForwardIterator
        +range(low, high, func) Count
        +clear()
        +size() Count
        +height() Count
        +order() Index
        +begin() / end() / rbegin() / rend()
        +tree_view() View
    }
    class View {
        +BTree* tree
        +root() Handle
        +children(page) Storage
        +valid(page) Bool
        +label(os, page)
    }
    class BTreePage~Traits~ {
        -Keys m_keys
        -Pages m_pages
        -Index m_count
        -Index m_maxKeys
        -Index m_maxKeysForChilds
        -BTreePage* m_parent
        -Compare m_comp
        -split_child(pos)
        -redistribute1(pos) Bool
        -redistribute2(pos) Bool
        -merge(pos) BTreeStatus
        -merge_root() BTreeStatus
        +insert(key, ref, unique) BTreeStatus
        +remove(key) BTreeStatus
        +search(key) Node*
        +seek(key, after) BTreePosition
        +split_root()
        +key(i, reverse) Node&
        +child(i, reverse) BTreePage*
        +parent() BTreePage*
        +position(page, reverse) Index
        +root_capacity(order) Index$
    }
    class Array~ArrayTraits~ {
        -value_type* m_data
        -Count m_size
        -Count m_capacity
        +push_back(value)
        +at(i) / operator_index(i)
        +back()
        +begin() / end()
        +swap(other)
    }
    class GeneralNode~T_R~ {
        -T m_value
        -R m_ref
        +getValue()
        +getRef()
    }
    class BTreeIterator~Page_Order_Reverse~ {
        -BTreePosition m_pos
        -go(pos)
        +operator++()
    }
    class GeneralIterator~Derived_T~ {
        #pointer m_ptr
        +operator*()
        +operator->()
        +operator==()
    }
    class BTreeTraversalPolicy~Order_Reverse~ {
        +first(root) BTreePosition$
        +next(pos) BTreePosition$
    }
    class BTreeTraversalBase~Reverse~ {
        +start(page)$
        +deepest(page)$
        +next_key(pos)$
        +climb(page, found)$
    }
    class BTreePosition~Page~ {
        +Page* page
        +Index index
    }

    LockableOp <|-- FullTraversalOps
    FullTraversalOps <|-- BTree
    TreeOrderOps <|-- BTree
    BTree *-- BTreePage : m_root
    BTree ..> View : tree_view()
    BTreePage *-- Array : m_keys, m_pages
    BTreePage o-- BTreePage : m_pages (unique_ptr), m_parent
    Array *-- GeneralNode : claves
    GeneralIterator <|-- BTreeIterator
    BTreeIterator *-- BTreePosition : m_pos
    BTreeIterator ..> BTreeTraversalPolicy : avanza con
    BTreeTraversalBase <|-- BTreeTraversalPolicy
    BTree ..> BTreeIterator : begin, end, recorridos
```

`$` = estático. Las especializaciones `BTreeTraversalPolicy<InOrder|PreOrder|PostOrder, Reverse>` heredan de `BTreeTraversalBase<Reverse>`. `key`, `child`, `parent`, `begin` y `end` usan *deducing this* (`this Self& self`) para dar versión constante o no con un solo método.

---

## 4. La página por dentro

Una página de orden 3 con 3 claves: `m_keys` tiene 4 celdas y `m_pages` 5 (una de más en cada uno para el desborde temporal antes de dividir).

```mermaid
flowchart TB
    subgraph PAGE["BTreePage (m_count = 3, m_maxKeys = 3)"]
        direction LR
        P0["m_pages[0]"]
        K0["m_keys[0]<br/>(10, ref)"]
        P1["m_pages[1]"]
        K1["m_keys[1]<br/>(20, ref)"]
        P2["m_pages[2]"]
        K2["m_keys[2]<br/>(30, ref)"]
        P3["m_pages[3]"]
        X["celda extra<br/>(overflow)"]
        P0 --- K0 --- P1 --- K1 --- P2 --- K2 --- P3 --- X
    end
    C0["claves #lt; 10"]
    C1["10 … 20"]
    C2["20 … 30"]
    C3["claves #gt; 30"]
    PAR["m_parent<br/>(nullptr en la raíz)"]

    P0 --> C0
    P1 --> C1
    P2 --> C2
    P3 --> C3
    PAGE -.-> PAR

    classDef key fill:#2e7d32,stroke:#1b5e20,color:#fff,stroke-width:2px
    classDef ptr fill:#ffe0b2,stroke:#ef6c00,color:#000,stroke-width:2px
    classDef extra fill:#eeeeee,stroke:#9e9e9e,color:#000,stroke-dasharray: 4 4
    class K0,K1,K2 key
    class P0,P1,P2,P3 ptr
    class X extra
```

| Constante / función | Valor (orden 3) | Significado |
|---|---|---|
| `split_sources` / `split_targets` | 2 / 3 | dos páginas llenas se dividen en tres (y tres se juntan en dos) |
| `fill_numerator / fill_denominator` | 2/3 | llenado mínimo |
| `min_order` | 3 | menor orden para que dividir 2 → 3 deje al menos una clave por página |
| `root_capacity(order)` | `2·3 + 1 = 7` | claves que admite la raíz |
| `min_keys()` | `2·3/3 = 2` | por debajo hay `underflow` |
| `is_root()` | `m_maxKeysForChilds != m_maxKeys` | la raíz se reconoce por tener otra capacidad que sus hijos |
| `lower_bound` / `upper_bound` | `std::lower_bound` / `std::upper_bound` sobre `m_keys` | búsqueda binaria dentro de la página |

Un `Run` (`keys` + `pages`) es la secuencia plana que se arma con `gather()` para repartir claves entre páginas y luego volcarla con `fill()`.

---

## 5. Insertar: redistribuir o dividir 2 → 3

```mermaid
sequenceDiagram
    autonumber
    actor U as Usuario
    participant BT as BTree
    participant R as m_root
    participant P as página interna
    participant H as hoja

    U->>BT: try_insert(k, ref)
    Note over BT: lock_guard(m_mutex)
    BT->>R: insert(k, ref, unique = true)
    R->>R: pos = lower_bound(k)
    R->>P: m_pages[pos]->insert(...)
    P->>H: m_pages[pos]->insert(...)
    H->>H: insert_at(m_keys, Node(k, ref), pos)
    H-->>P: overflow (m_count #gt; m_maxKeys)
    alt hay hueco en una hermana
        P->>P: redistribute1(pos): r2l o l2r a través del padre
        P-->>R: ok
    else ambas hermanas llenas
        P->>P: split_child(pos): gather 2 páginas → split en 3 → place
        P-->>R: overflow si P quedó con una clave de más
    end
    opt la raíz se desbordó
        BT->>R: split_root(): 3 hijos, el árbol crece un nivel
    end
    BT->>BT: ++m_size
    BT-->>U: true (false si duplicate)
```

**División 2 → 3** con orden 3: el hijo desbordado (4 claves) y su hermana llena (3) se juntan con la clave separadora del padre (8 claves) y se reparten en 3 páginas de 2 con 2 claves que suben.

```mermaid
flowchart TB
    subgraph ANTES["antes: hijo desbordado + hermana llena"]
        direction TB
        pa["padre: … | <b>40</b> | …"]
        a1["10 | 20 | 30"]
        a2["50 | 60 | 70 | 80"]
        pa --> a1
        pa --> a2
    end
    subgraph DESPUES["después: tres páginas de 2/3"]
        direction TB
        pb["padre: … | <b>30</b> | <b>60</b> | …"]
        b1["10 | 20"]
        b2["40 | 50"]
        b3["70 | 80"]
        pb --> b1
        pb --> b2
        pb --> b3
    end
    ANTES ==>|"gather(pos, 2) → split(run, 3) → place(pos, up)"| DESPUES

    classDef up fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:2px
    classDef leaf fill:#e8f5e9,stroke:#2e7d32,color:#000,stroke-width:2px
    classDef full fill:#ffcdd2,stroke:#c62828,color:#000,stroke-width:2px
    class pa,pb up
    class b1,b2,b3 leaf
    class a1,a2 full
```

`split_root()` hace lo mismo con la raíz sola: con 8 claves (capacidad 7 + 1) se queda con 2 claves y 3 hijos de 2.

---

## 6. Eliminar: sucesor, redistribuir o juntar 3 → 2

```mermaid
flowchart TD
    S["remove(k) en la página"]
    M{"¿k está en<br/>esta página?"}
    L{"¿es hoja?<br/>(m_pages[pos+1] nulo)"}
    DEL["remove_at(m_keys, pos)<br/>devuelve underflow_status()"]
    SW["swap(m_keys[pos], sucesora)<br/>sucesora = m_pages[pos+1]->first()<br/>pos = pos + 1"]
    NF{"¿hay subpágina<br/>en pos?"}
    NOTF["notfound"]
    REC["status = m_pages[pos]->remove(k)"]
    U{"¿underflow?"}
    OK["devuelve status"]
    T{"treat_underflow(pos)<br/>redistribute1 ‖ redistribute2"}
    OK2["ok"]
    RT{"¿raíz con 2 claves?"}
    MR["merge_root()<br/>el árbol pierde un nivel"]
    MG["merge(pos): 3 hijos → 2<br/>devuelve underflow_status()"]

    S --> M
    M -->|"sí"| L
    L -->|"sí"| DEL
    L -->|"no"| SW --> REC
    M -->|"no"| NF
    NF -->|"no"| NOTF
    NF -->|"sí"| REC
    REC --> U
    U -->|"no"| OK
    U -->|"sí"| T
    T -->|"sí"| OK2
    T -->|"no"| RT
    RT -->|"sí"| MR
    RT -->|"no"| MG

    style DEL fill:#c8e6c9,stroke:#2e7d32,color:#000
    style NOTF fill:#ffcdd2,stroke:#c62828,color:#000
    style MR fill:#6a1b9a,stroke:#4a148c,color:#fff
    style MG fill:#ef6c00,stroke:#e65100,color:#fff
    style T fill:#b2ebf2,stroke:#00838f,color:#000
```

| Paso | Qué hace | Cuándo falla |
|---|---|---|
| `redistribute1(pos)` | pide claves a la hermana inmediata con más claves (`l2r` / `r2l` a través del padre) | la hermana no tiene de sobra (`has_spare()`); en un extremo corre `pos` al centro |
| `redistribute2(pos)` | usa **las dos** hermanas de `pos`, pasando claves en cadena | las tres páginas juntas tienen `3 · min_keys + 1` claves |
| `merge(pos)` | `gather(pos − 1, 3)` → llena la primera hasta `m_maxKeys`, sube una separadora, el resto a la segunda; borra la tercera | — (puede propagar `underflow` al padre) |
| `merge_root()` | la raíz con 2 claves absorbe sus 3 hijos (`3 · 2 + 1 = 7` = capacidad de la raíz) | — |

```mermaid
flowchart LR
    subgraph A3["3 páginas (una con underflow)"]
        direction TB
        p3["padre: … | 30 | 60 | …"]
        x1["10 | 20"]
        x2["40"]
        x3["70 | 80"]
        p3 --> x1
        p3 --> x2
        p3 --> x3
    end
    subgraph A2["2 páginas"]
        direction TB
        p2["padre: … | 60 | …"]
        y1["10 | 20 | 30"]
        y2["40 | 70 | 80"]
        p2 --> y1
        p2 --> y2
    end
    A3 ==>|"merge(pos)"| A2

    classDef bad fill:#ffcdd2,stroke:#c62828,color:#000,stroke-width:2px
    classDef ok fill:#e8f5e9,stroke:#2e7d32,color:#000,stroke-width:2px
    class x2 bad
    class y1,y2 ok
```

---

## 7. Iteradores sin pila: `BTreeTraversalPolicy`

`BTreeIterator<Page, Order, Reverse>` solo guarda una `BTreePosition` (página + índice). Para volver usa `m_parent`; `position(page, reverse)` dice por qué subpágina se llegó. El recorrido inverso es el **mismo algoritmo en espejo**: `key(i, reverse)` y `child(i, reverse)` cuentan desde la derecha.

```mermaid
flowchart TB
    subgraph IT["BTreeIterator"]
        direction LR
        POS["m_pos = (page, index)"]
        PTR["m_ptr = #amp;page->key(index, Reverse)"]
        POS --> PTR
    end
    INC["operator++()"]
    POL["Policy::next(m_pos)"]
    BASE["BTreeTraversalBase#lt;Reverse#gt;<br/>start · deepest · next_key · climb"]

    INC --> POL --> BASE
    POL -->|"go(pos)"| IT

    style IT fill:#e0f7fa,stroke:#00838f,color:#000,stroke-width:2px
    style BASE fill:#00838f,stroke:#006064,color:#fff,stroke-width:2px
```

**InOrder `next(pos)`** (el que usan `begin()`, `call`, `range`, `<<`):

```mermaid
flowchart TD
    N["next(page, i)"]
    R{"¿child(i + 1)<br/>existe?"}
    D["deepest(child(i + 1)), índice 0<br/>(baja siempre por la primera subpágina)"]
    K{"¿i + 1 #lt; size()?"}
    S["(page, i + 1)"]
    C["climb: sube por m_parent hasta un<br/>padre donde la posición de llegada j #lt; size()"]
    P["(padre, j)"]
    E["fin (page = nullptr)"]

    N --> R
    R -->|"sí"| D
    R -->|"no (hoja)"| K
    K -->|"sí"| S
    K -->|"no"| C
    C -->|"encontrado"| P
    C -->|"llegó a la raíz"| E

    style D fill:#c8e6c9,stroke:#2e7d32,color:#000
    style S fill:#c8e6c9,stroke:#2e7d32,color:#000
    style P fill:#c8e6c9,stroke:#2e7d32,color:#000
    style E fill:#ffcdd2,stroke:#c62828,color:#000
```

| Política | `first(root)` | `next(pos)` |
|---|---|---|
| `InOrder` | `deepest(root)`, índice 0 | hijo derecho → siguiente clave → `climb` hasta `j < size()` |
| `PreOrder` | `(root, 0)` | siguiente clave → `child(0)` → `climb` y bajar a `child(j + 1)` |
| `PostOrder` | `deepest(root)`, índice 0 | siguiente clave → si `j < size()` `deepest(child(j + 1))`, si no `(padre, 0)` |

`TreeOrderOps` arma los seis recorridos con `TreeTraversal<Iterator<const Page, Order, Reverse>, const Page*>`. Como en el árbol binario, `ReversePreOrder` es `PostOrder` en espejo y `ReversePostOrder` es `PreOrder` en espejo.

---

## 8. Búsqueda, rangos y concurrencia

```mermaid
sequenceDiagram
    autonumber
    actor U as Usuario
    participant BT as BTree
    participant R as m_root
    participant P as páginas

    U->>BT: range(low, high, func)
    Note over BT: lock_guard(m_mutex) durante todo el recorrido
    BT->>R: seek(high, after = true)
    R->>P: upper_bound en cada nivel, baja por m_pages[pos]
    P-->>BT: last = BTreePosition
    BT->>R: seek(low, after = false)
    R->>P: lower_bound en cada nivel
    P-->>BT: it = BTreePosition
    loop it != last #amp;#amp; it != end()
        BT->>U: func(*it)
        BT->>BT: ++it (InOrder sin pila)
    end
    BT-->>U: visitados
```

| Método | Toma el mutex | Devuelve |
|---|---|---|
| `insert`, `try_insert`, `remove`, `clear`, `swap` | ✔ (`swap` usa `scoped_lock` de los dos) | `void` / `Bool` |
| `find`, `find_ref`, `contains`, `size`, `height` | ✔ | copias (`optional`), válidas tras soltar el lock |
| `range(low, high, f)` | ✔ todo el recorrido | cantidad visitada |
| `begin`, `end`, `lower_bound`, `upper_bound` | ✘ | iteradores: no usar mientras otro hilo modifica |
| `call`, `FirstThat`, `<<`, `>>`, `print_tree` | ✔ (`LockedTraversal::run` en los Ops) | — |

Copia: `BTree(const BTree&)` bloquea a `other`, copia en profundidad la raíz (`BTreePage(const BTreePage&)` recursivo, re-adoptando hijos) y la intercambia. Move: `noexcept`, delega en `swap`.

---

## 9. Qué cubre la demo

| Comando | Qué prueba |
|---|---|
| `./main btree` | `Demo<BTreeOf<TX>, BTreeOf<TX, greater>>` (interfaz común de contenedores) |
| | 62 caracteres con orden 3: `try_insert`, rechazo de duplicado, `print_tree` (normal y `Sideways`), `find_ref` |
| | Persistencia `<<` / `>>` a `btree.txt` y comparación de refs |
| | 62 `remove` con `CheckTree` tras cada uno, hasta dejar el árbol vacío |
| | `TestRange<BTreeOf<TX, less, 4>>`: `lower_bound`, `upper_bound`, `range` |
| | `TestBTreePersistence`: vacío, duplicados, extremos, órdenes 3/4/7, `greater`, copia, move, texto inválido |
| | `TestBTreeRace`: 100 000 inserciones en varios hilos, `try_insert` disputado (un ganador por clave), insert/remove mezclado con lectores |
