# HashTable, MerkleTree, Sheet e índices SQL

Contenido:

1. [La idea](#1-la-idea)
2. [Piezas base: Nodos, Traits, Iteradores y Ops](#2-piezas-base-nodos-traits-iteradores-y-ops)
3. [Clases: herencia y composición](#3-clases-herencia-y-composición)
4. [HashTable (resumen)](#4-hashtable-resumen)
5. [MerkleTree y Sha256 (resumen)](#5-merkletree-y-sha256-resumen)
6. [Qué cubre cada demo](#6-qué-cubre-cada-demo)
7. [ExprTree y Sheet (hoja de cálculo)](#7-exprtree-y-sheet-hoja-de-cálculo)
8. [Índices SQL: B-tree, Hash y GiST](#8-índices-sql-b-tree-hash-y-gist)

---

## 1. La idea

```mermaid
flowchart LR
    BTB["<b>BinaryTreeBase</b><br/><br/>raíz, copia, clear, height,<br/>View, 6 recorridos"]
    BT["<b>BinaryTree → AVL</b><br/><br/>ordena con #lt;<br/>insert · remove · find"]
    HT["<b>HASHTABLE</b><br/><br/>clave → valor<br/>interfaz de mapa<br/>contiene un AVL"]
    MT["<b>MERKLETREE</b><br/><br/>árbol de hashes<br/>hojas = datos, raíz = resumen"]
    ET["<b>EXPRTREE</b><br/><br/>AST de una fórmula<br/>evaluación iterativa con tablas"]
    SH["<b>SHEET</b><br/><br/>hoja de cálculo<br/>celdas + fórmulas"]

    BTB ==>|"hereda"| BT
    BTB ==>|"hereda"| MT
    BTB ==>|"hereda"| ET
    BT ==>|"se usa dentro de (composición)"| HT
    HT ==>|"m_cells"| SH
    ET ==>|"uno por fórmula"| SH

    classDef base fill:#455a64,stroke:#263238,color:#ffffff,stroke-width:3px
    classDef bt fill:#2e7d32,stroke:#1b5e20,color:#ffffff,stroke-width:3px
    classDef ht fill:#ef6c00,stroke:#e65100,color:#ffffff,stroke-width:3px
    classDef mt fill:#6a1b9a,stroke:#4a148c,color:#ffffff,stroke-width:3px
    classDef et fill:#00838f,stroke:#006064,color:#ffffff,stroke-width:3px
    classDef sh fill:#ad1457,stroke:#880e4f,color:#ffffff,stroke-width:3px
    class BTB base
    class BT bt
    class HT ht
    class MT mt
    class ET et
    class SH sh
```

- **HashTable** no hereda de nada: guarda un `AVLTree` y le reenvía el trabajo. Las claves quedan ordenadas con `<`.
- **MerkleTree** hereda de `BinaryTreeBase`: reutiliza raíz, copia, `clear`, altura, visualización y recorridos, pero no ordena ni busca.
- **ExprTree** hereda de `BinaryTreeBase` igual que el Merkle: arma sus nodos a mano según la gramática, usa `PostOrder` como iterador por defecto para recorridos/impresión y evalúa con una pila explícita de tareas y despacho por tablas (`kind_handlers` / `task_handlers`).
- **Sheet** junta piezas: guarda las celdas en una `HashTable<string, string>` y, al pedir una fórmula, construye y evalúa un `ExprTree`.

---

## 2. Piezas base: Nodos, Traits, Iteradores y Ops

Cada contenedor se arma combinando 4 piezas: **Nodos** (dónde vive el dato), **Traits** (paquete `using` con nodo, iteradores y comparador), **Iteradores** (`BinaryTreeIterator<Node, Order, Reverse>` con políticas de recorrido sin pila ni recursión) y **Ops** (mixins con `m_mutex`, `call`, `FirstThat`, `<<`, `>>`, `print_tree`).

### Nodos (`value` y `ref`)

| Contenedor | Nodo | `value` | `ref` | Extra |
|---|---|---|---|---|
| `BinarySearchTree<T>` | `BinaryTreeNode<T>` | dato | `Ref` (`long long`) | — |
| `AVLSearchTree<T>` | `AVLNode<T, R>` (CRTP) | dato | `Ref` | `m_balance` (−2…+2) |
| `HashTable<Traits>` | `AVLNode<Key, Value>` | **clave** | **valor** | `m_balance` |
| `MerkleTree` | `MerkleNode<Digest>` (CRTP) | hash del bloque / hijos | índice de hoja / `-1` | — |
| `ExprTree` | `BinaryTreeNode<ExprItem>` | `kind`, `text`, `number` | `-1` | — |
| `Sheet` (en su HashTable) | `AVLNode<string, string>` | nombre de celda (`B1`) | texto (`=(A1+A2)*2`) | comillas si tiene `,` `)` `(` `[` `]` |

### Traits y Aliases (`traits.h`, `aliases.h`)

| Alias | Tipo real | `ForwardIterator` | Extra |
|---|---|---|---|
| `BinarySearchTree<T, Cmp>` | `BinaryTree<BinaryTreeTraits<T, Cmp>>` | InOrder | `Compare`, `ref_type` |
| `AVLSearchTree<T, Cmp>` | `AVLTree<AVLTraits<T, Cmp>>` | InOrder | `Compare`, `ref_type` |
| `HashTableOf<K, V, Cmp>` | `HashTable<HashTableTraits<K, V, Cmp>>` | InOrder (vía `EntryIterator`) | `Tree = AVLTree<...>` |
| `MerkleOf<T, Hasher>` | `MerkleTree<MerkleTreeTraits<T, Hasher>>` | PostOrder | `Hasher`, `Digest` |
| `ExprTreeOf<Number>` | `ExprTree<ExprTreeTraits<Number>>` | PostOrder | `number_type`, `Sequence<U>` |
| `SheetOf<Number>` | `Sheet<SheetTraits<Number>>` | — | `Cells`, `Formula`, `Cache`, `Sequence<U>` |

- **PostOrder por defecto** en `MerkleTree` y `ExprTree`: los hijos (bloques / operandos) se procesan antes que el padre (hash combinado / operador).
- **Ops**: `SearchTraversalOps` (BinaryTree, AVL, HashTable), `MerkleTraversalOps` (MerkleTree, sin `>>` genérico), `ExprTraversalOps` (ExprTree, sin `>>`), `FullTraversalOps` (Vector) y `SheetTraversalOps` (`PrintableOp`, `ReadableOp`, `VisualOp`, `LockableOp` para Sheet). Todos toman `m_mutex` en `LockedTraversal::run` o en los métodos públicos de `Sheet`.

---

## 3. Clases: herencia y composición

```mermaid
classDiagram
    direction TB
    class Ops~TraversalOps~ {
        +mutex()
        +call()
        +FirstThat()
        +print_tree()
    }
    class BinaryTreeBase~Traits_Ops~ {
        #NodePtr m_root
        #reset()*
        #print_node(os, node)*
        #height(node)*
        +size() size_t*
        +empty() bool
        +clear()
        +height() size_t
        +tree_view() View
        +InOrder()
        +PreOrder()
        +PostOrder()
    }
    class BinaryTree~Traits_Ops~ {
        -size_t m_size
        -Compare m_comp
        +insert(value, ref)
        +try_insert(value, ref) pair
        +remove(value) bool
        +find(value) value_type*
        +locate(value) ForwardIterator
        +contains(value) bool
        +operator_index(value) ref_type&
        #after_insert(node)*
        #after_remove(parent, side)*
        #replacement(node)*
        #take_place(repl, node)*
    }
    class AVLTree~Traits_Ops~ {
        #after_insert(node)
        #after_remove(parent, side)
        #replacement(node)
        #take_place(repl, node)
        -rotate(x, dir)
        -redistribute(x)
    }
    class HashTable~Traits~ {
        -Tree m_tree
        +operator_index(key) Value&
        +at(key) Value&
        +insert(entry) pair
        +emplace(args) pair
        +find(key) iterator
        +erase(key) size_t
        +erase(it) iterator
    }
    class MerkleTree~Traits_Ops~ {
        -Level m_leaves
        +root_hash() Digest
        +push_back(block)
        +update(i, block)
        +proof(i) Proof
        +verify(block, proof, root) bool$
    }
    class ExprTree~Traits_Ops~ {
        -size_t m_size
        +ExprTree(formula)
        +evaluate(resolve, expand) Value
        +to_number(text, out) bool$
    }
    class SheetTraversalOps {
        PrintableOp, ReadableOp, VisualOp, LockableOp
    }
    class Sheet~Traits_Ops~ {
        -Cells m_cells
        -evaluate(name, cache, active) Value
        -expand(range, args, cache, active)
        +set(name, source)
        +remove(name) bool
        +value(name) Number
        +text(name) string
        +formula(name) Formula
        +table_view() TableView
        +print_table(os)
        +print(os)
        +write_stream(os)
        +read_stream(is)
    }
    Ops <|-- BinaryTreeBase
    BinaryTreeBase <|-- BinaryTree
    BinaryTreeBase <|-- MerkleTree
    BinaryTreeBase <|-- ExprTree
    BinaryTree <|-- AVLTree
    HashTable *-- AVLTree : m_tree
    SheetTraversalOps <|-- Sheet
    Sheet *-- HashTable : m_cells
    Sheet ..> ExprTree : crea uno por fórmula
```

`*` = virtual · `$` = estático. `BinaryTree` define el algoritmo fijo y deja ganchos (`after_insert`, `after_remove`, `replacement`, `take_place`) que `AVLTree` implementa con `lean()`, `relax()` y `redistribute()`.

---

## 4. HashTable (resumen)

`HashTable` envuelve un `AVLTree` (`m_tree`) donde cada `AVLNode<Key, Value>` guarda la clave en `value` y el valor en `ref`. `EntryIterator` adapta el `BinaryTreeIterator` (InOrder) para entregar pares `(const Key&, Value&)`.

```mermaid
flowchart LR
    U["tabla[#quot;ana#quot;] = 21"] --> HT["<b>HashTable</b><br/>reenvía a m_tree"]
    HT --> N["<b>AVLNode#lt;Key, Value#gt;</b><br/>value = #quot;ana#quot; · ref = 21"]
    N --> EI["<b>EntryIterator</b><br/>*it → pair(const Key#, Value#)"]

    style HT fill:#ef6c00,stroke:#e65100,color:#fff
    style N fill:#e3f2fd,stroke:#1565c0,color:#000
    style EI fill:#c8e6c9,stroke:#2e7d32,color:#000
```

| Operación | Si la clave ya existe | Si no existe |
|---|---|---|
| `tabla[k]` | devuelve `Value&` | inserta `{k, Value{}}` |
| `insert({k, v})` / `emplace(k, v)` | no modifica, `second = false` | inserta, `second = true` |
| `find(k)` / `at(k)` | iterador / `Value&` | `end()` / `std::out_of_range` |
| `erase(k)` / `erase(it)` | borra (en `erase(it)` avanza `next = it++` antes de borrar) | `0` |

---

## 5. MerkleTree y Sha256 (resumen)

`MerkleTree` construye un árbol binario de hashes de abajo hacia arriba (`build()`), guardando punteros a las hojas en `m_leaves` para acceder en $O(1)$ al índice `i`. `update(i, block)` y `push_back(block)` recomputan solo el camino hasta la raíz en $O(\log n)$ hashes.

`proof(3)` (bloque **D**) guarda únicamente los **hermanos** del camino (en naranja) para reconstruir la raíz con `verify()`:

```mermaid
flowchart TB
    R["<b>raíz</b> = H(h1 || E)"]
    N1["h1 = H(h2 || h3)"]
    N2["<b>h2</b> · paso 2<br/>hermano izq"]
    N3["h3"]
    E["<b>E</b> · paso 3<br/>hermano der"]
    A["A"]
    B["B"]
    C["<b>C</b> · paso 1<br/>hermano izq"]
    D["<b>D</b> (bloque a probar)"]

    R --> N1
    R --> E
    N1 --> N2
    N1 --> N3
    N2 --> A
    N2 --> B
    N3 --> C
    N3 --> D

    classDef target fill:#2e7d32,stroke:#1b5e20,color:#fff,stroke-width:3px
    classDef sib fill:#ef6c00,stroke:#e65100,color:#fff,stroke-width:3px
    classDef rest fill:#eeeeee,stroke:#9e9e9e,color:#000
    class D target
    class C,N2,E sib
    class R,N1,N3,A,B rest
```

| Hasher | `leaf(bloque)` | `combine(izq, der)` | Nodo impar |
|---|---|---|---|
| `StdMerkleHasher<T>` (defecto) | `mix(0x00, std::hash(bloque))` | `mix(mix(0x01, izq), der)` | sube |
| `Sha256MerkleHasher<T>` | `SHA256(0x00 + bloque)` | `SHA256(0x01 + izq + der)` | sube |
| `BitcoinMerkleHasher` | el txid tal cual | `SHA256(SHA256(izq + der))` | se duplica |

- **`Sha256` (`sha256.h`)**: procesamiento incremental (`update()` en bloques de 64 bytes → `compress()` de 64 rondas, `finish()` con padding `0x80` + longitud). `Sha256Digest` soporta `display_hex()` / `from_display_hex()` con bytes invertidos para validar contra el bloque 170 de Bitcoin.

---

## 6. Qué cubre cada demo

| Comando | Qué prueba |
|---|---|
| `./main hash` / `hash-steps` | `MapLike` (`[]`, `at`, `insert`, `emplace`, `find`, `erase`, comillas, `<<`/`>>`) + `TreeLike` sobre `AVLTree` |
| `./main merkle-base` / `merkle-steps` | `MerkleLike` (`proof`, `verify`, `update`, `push_back`, copia, persistencia, concurrencia) |
| `./main merkle-bitcoin` | Raíz real del bloque 170 de Bitcoin y `MerkleLike` con SHA-256 |
| `./main sheet` / `sheet-steps` | Fórmulas, AST en PostOrder, errores (`#DIV/0`, `#CICLO`, `#NAME`, `#SYNTAX`), archivo y 4 hilos en paralelo |

---

## 7. ExprTree y Sheet (hoja de cálculo)

Detalle completo en `docs/13_spreadsheet_implementacion.md`. Código en `containers/spreadsheet/exprtree.h` y `containers/spreadsheet/spreadsheet.h`.

### 7.1 De texto a número

```mermaid
flowchart LR
    T["<b>texto</b><br/>#quot;=(A1+A2)*2#quot;"]
    K["<b>tokenize</b><br/>( A1 + A2 ) * 2 End"]
    P["<b>Parser</b><br/>descenso recursivo<br/>compare · expr · term · power · unary · primary"]
    A["<b>AST</b><br/>ExprTree<br/>(BinaryTreeBase)"]
    E["<b>evaluate</b><br/>pila de tareas + tablas"]
    V["<b>60</b>"]

    T --> K --> P --> A --> E --> V

    classDef s fill:#b2ebf2,stroke:#00838f,color:#000,stroke-width:2px
    class K,P,E s
    style T fill:#fce4ec,stroke:#ad1457,color:#000
    style A fill:#00838f,stroke:#006064,color:#fff,stroke-width:3px
    style V fill:#c8e6c9,stroke:#2e7d32,color:#000,stroke-width:2px
```

Las celdas solo guardan **texto**. El AST se construye cuando se pide el valor y se descarta al terminar, así que cambiar `A1` se refleja automáticamente en todo lo que depende de ella (cascada).

### 7.2 Los paréntesis deciden la forma del árbol

Cada nivel de la gramática llama al siguiente, más fuerte: `expr` (+ −) → `term` (* /) → `power` (^) → `unary` (−) → `primary` (número, celda, `(expr)`, función). Un `(` vuelve a empezar desde `expr` y devuelve un subárbol completo. **El paréntesis no genera nodo.**

```mermaid
flowchart TB
    subgraph PAR["(A1+A2)*2 → 60 (el paréntesis deja + debajo de *)"]
        direction TB
        m1(("*")) -->|"izq"| p1(("+"))
        m1 -->|"der"| n2(("2"))
        p1 -->|"izq"| a1(("A1"))
        p1 -->|"der"| a2(("A2"))
    end
    subgraph NOPAR["A1+A2*2 → 50 (sin paréntesis, * queda debajo de +)"]
        direction TB
        p2(("+")) -->|"izq"| b1(("A1"))
        p2 -->|"der"| m2(("*"))
        m2 -->|"izq"| b2(("A2"))
        m2 -->|"der"| n3(("2"))
    end

    classDef op1 fill:#00838f,stroke:#006064,color:#fff,stroke-width:2px
    classDef op2 fill:#ad1457,stroke:#880e4f,color:#fff,stroke-width:2px
    classDef leaf fill:#c8e6c9,stroke:#2e7d32,color:#000,stroke-width:2px
    class m1,p1 op1
    class p2,m2 op2
    class n2,a1,a2,b1,b2,n3 leaf
```

| Fórmula | PostOrder | Resultado (A1=10, A2=20) |
|---|---|---|
| `(A1+A2)*2` | `A1 A2 + 2 *` | 60 |
| `A1+A2*2` | `A1 A2 2 * +` | 50 |
| `2^3^2` | `2 3 2 ^ ^` (`^` asocia a la derecha) | 512 |
| `-2^2` | `2 - 2 ^` (`unary` está debajo de `power`) | 4 |

### 7.3 Funciones con N argumentos en un árbol binario

Un nodo binario no tiene N hijos: los argumentos se encadenan con nodos `,` hacia la derecha y la función tiene un solo hijo. Un rango es **una hoja** (`A1:A3`), porque aporta todas las celdas del rectángulo.

```mermaid
flowchart TB
    S(("SUMA"))
    C1((","))
    R["A1:A3<br/>(hoja Range)"]
    C2((","))
    F(("4"))
    N(("−"))
    U(("1"))

    S --> C1
    C1 -->|"izq"| R
    C1 -->|"der"| C2
    C2 -->|"izq"| F
    C2 -->|"der"| N
    N --> U

    classDef fn fill:#ad1457,stroke:#880e4f,color:#fff,stroke-width:2px
    classDef list fill:#ffe0b2,stroke:#ef6c00,color:#000,stroke-width:2px
    classDef op fill:#00838f,stroke:#006064,color:#fff,stroke-width:2px
    classDef leaf fill:#c8e6c9,stroke:#2e7d32,color:#000,stroke-width:2px
    class S fn
    class C1,C2 list
    class N op
    class R,F,U leaf
```

| Nodo (`ExprItem::Kind`) | Hijos | En `evaluate()` (pila de tareas + tablas) |
|---|---|---|
| `Number` / `String` / `Ref` | 0 | apila `Value` (número, texto o `resolve(ref)`) |
| `Range` | 0 | en función expande sus celdas; fuera de agregadas exige 1 celda o `#VALUE` |
| `Negate` | 1 | encola `Op::Negate` y evalúa al hijo |
| `Binary` (`+ - * / ^ = <> < > <= >=`) | 2 | encola `Op::Binary` y evalúa ambos hijos (despacha en `ExprOps::binary_ops()`) |
| `List` (`,`) | 2 | encadena los argumentos de una función |
| `Call` (`SUMA`, `PROM`, `MAX`, `MIN`, `CONTAR`, `SI`, `CONCAT`, `LARGO`) | 0 o 1 | encola argumentos y `Op::Call` (o `SiBranch` con cortocircuito en `SI`) |

La pila guarda **listas** porque un rango aporta varios valores; un operador exige listas de un solo valor (si no, `#VALUE`). Para `SUMA(A1:A3, 4, -1)` con 10, 20 y 30:

```
A1:A3 → [10,20,30]
4     → [10,20,30] [4]
1     → [10,20,30] [4] [1]
-     → [10,20,30] [4] [-1]
,     → [10,20,30] [4,-1]
,     → [10,20,30,4,-1]
SUMA  → [63]
```

### 7.4 `value("B1")`: la hoja y el AST se llaman entre sí

`ExprTree` no conoce la hoja: `Sheet` le pasa dos funciones, `resolve` (valor de una celda) y `expand` (valores de un rango). Ambas vuelven a llamar a `Sheet::evaluate`, y esa recursión recorre las dependencias.

```mermaid
sequenceDiagram
    autonumber
    actor U as Usuario
    participant SH as Sheet
    participant HT as m_cells (HashTable)
    participant ET as ExprTree

    U->>SH: value("b1")
    SH->>SH: normalize_ref → "B1"
    Note over SH: bloquea m_mutex (una sola vez) + crea Cache y ActiveSet locales
    SH->>HT: find("B1") → "=(A1+A2)*2"
    SH->>SH: active.insert("B1")
    SH->>ET: ExprTree("(A1+A2)*2")
    Note over ET: tokenize + Parser → AST
    SH->>ET: evaluate(resolve, expand)
    loop Pila de tareas (EvalCtx + tablas): A1 · A2 · + · 2 · *
        ET->>SH: resolve("A1")
        SH->>HT: find("A1") → "10"
        SH-->>ET: Value(10)
        ET->>ET: despacha en kind_handlers / task_handlers
    end
    ET-->>SH: Value(60)
    SH->>SH: active.erase("B1") + cache["B1"] = 60
    SH-->>U: 60
```

Los métodos privados (`evaluate`, `expand`) **no** toman el mutex: `std::mutex` no es recursivo y la cadena `B1 → A1` se bloquearía a sí misma. Lo toma solo el método público de entrada.

### 7.5 Ciclos con `ActiveSet` y errores

`ActiveSet` (`std::unordered_set<std::string>` local por consulta) guarda las celdas a medio evaluar en $O(1)$ amortizado. Si una celda aparece otra vez mientras sigue en el conjunto, hay un ciclo (`#CICLO`); si la cadena supera `expr_max_depth` (`512`) sin repetirse, lanza `#LIMITE`.

```mermaid
sequenceDiagram
    autonumber
    participant SH as Sheet::evaluate
    participant A as ActiveSet (local)

    SH->>A: D1 = "=D2" → insert D1
    Note over A: {D1}
    SH->>A: resolve(D2): D2 = "=D1+1" → insert D2
    Note over A: {D1, D2}
    SH->>A: resolve(D1): ¿D1 en ActiveSet?
    A-->>SH: sí → throw #CICLO
    Note over SH,A: el catch(...) borra D2 y D1 aunque haya error
```

| Error | Cuándo | Lo lanza |
|---|---|---|
| `#SYNTAX` | carácter inválido, `(` sin cerrar, tokens sobrantes | tokenizer / Parser |
| `#DIV/0` | división por 0, `PROM()` sin números | `ExprOps::binary_ops` / `functions` |
| `#NAME` | función desconocida | `ExprOps::call` |
| `#VALUE` | celda de texto en una operación, rango > 1 celda fuera de agregadas | `ExprValue::number` / `ExprTree` |
| `#REF` | celda vacía o referencia inválida | `Sheet::evaluate` / `normalize_ref` |
| `#CICLO` | referencia circular | `Sheet::evaluate` |
| `#LIMITE` | profundidad > `expr_max_depth` (`512`) | `Sheet::evaluate` / `Parser` |
| `#NUM` | resultado aritmético no finito (`inf`/`nan`) | `ExprOps::checked_number` |

`value()` deja salir el error (`SheetError`); `text()` y `print()` lo muestran como texto en la celda.

### 7.6 Persistencia: reutiliza los mixins del AVL

```mermaid
flowchart LR
    S["<b>Sheet</b><br/>operator#lt;#lt; / #gt;#gt;<br/>(toma el mutex)"]
    H["<b>HashTable</b><br/>reenvía a m_tree"]
    A["<b>AVLTree</b><br/>PrintableOp · ReadableOp"]
    CS["<b>container_stream</b><br/>write · read_nodes"]
    G["<b>GeneralNode</b><br/>write_field / read_field<br/>comillas si hace falta"]
    F[("hoja.txt<br/>[(A1,10),(B1,#quot;=(A1+A2)*2#quot;)]")]

    S --> H --> A --> CS --> G --> F

    classDef sh fill:#ad1457,stroke:#880e4f,color:#fff,stroke-width:2px
    classDef ht fill:#ffe0b2,stroke:#ef6c00,color:#000,stroke-width:2px
    classDef ops fill:#fff59d,stroke:#f9a825,color:#000,stroke-width:2px
    class S sh
    class H,A ht
    class CS,G ops
```

Al leer, la hoja carga primero una tabla temporal, valida cada nombre con `normalize` y solo entonces reemplaza `m_cells`. Si algo falla, el stream queda en `failbit` y **la hoja no cambia**.

### 7.7 Concurrencia

Todos los métodos públicos (`set`, `remove`, `value`, `text`, `formula`, `print`, `<<`, `>>`) toman `m_mutex` al entrar y lo liberan al salir. `DemoSheet` lanza 4 hilos con 800 `set` y 800 `value` en paralelo y comprueba que `SUMA(E1:E800) == 800`.

---

## 8. Índices SQL: B-tree, Hash y GiST

Detalle en `docs/14_indices_sql.md`; ejemplos ejecutables en `indices/btree.sql`, `indices/hash.sql` e `indices/gist.sql` (PostgreSQL, terminan en `ROLLBACK`).

### 8.1 Qué es un índice

Una estructura **aparte** de la tabla que guarda pares *(clave, TID)*, donde el TID es la dirección de la fila en el heap: `(página, posición)`.

```mermaid
flowchart LR
    Q["WHERE nota = 18"]
    I["<b>índice</b><br/>clave → TID"]
    H1["heap pág. 3<br/>fila 7"]
    H2["heap pág. 9<br/>fila 2"]
    ALL["Seq Scan:<br/>leer TODAS las páginas"]

    Q ==>|"con índice"| I
    I -->|"(3, 7)"| H1
    I -->|"(9, 2)"| H2
    Q -.->|"sin índice"| ALL

    style I fill:#455a64,stroke:#263238,color:#fff,stroke-width:3px
    style ALL fill:#ffcdd2,stroke:#c62828,color:#000
```

### 8.2 B-tree: el AVL con cientos de claves por nodo

```mermaid
flowchart TB
    R["<b>raíz</b> · página 8 KB<br/>500 | 1000"]
    I1["interno<br/>100 | 200 | …"]
    I2["interno<br/>600 | 700 | …"]
    I3["interno<br/>1100 | …"]
    L1["hoja<br/>1 … 99"]
    L2["hoja<br/>100 … 199"]
    L3["hoja<br/>500 … 599"]
    L4["hoja<br/>1000 … 1099"]

    R --> I1
    R --> I2
    R --> I3
    I1 --> L1
    I1 --> L2
    I2 --> L3
    I3 --> L4
    L1 <-.->|"enlazadas"| L2
    L2 <-.-> L3
    L3 <-.-> L4

    classDef root fill:#2e7d32,stroke:#1b5e20,color:#fff,stroke-width:3px
    classDef inner fill:#a5d6a7,stroke:#2e7d32,color:#000,stroke-width:2px
    classDef leaf fill:#e8f5e9,stroke:#2e7d32,color:#000,stroke-width:2px
    class R root
    class I1,I2,I3 inner
    class L1,L2,L3,L4 leaf
```

| | AVL del proyecto | B-tree de PostgreSQL |
|---|---|---|
| Claves por nodo | 1 | cientos (una página de 8 KB) |
| Altura con 27 millones de claves | ~25 | 3 |
| Balanceo | rotaciones | dividir páginas llenas |
| Recorrer un rango | iterador InOrder con `m_pParent` | hojas enlazadas |

Sirve para `=`, `<`, `BETWEEN`, `ORDER BY`, `MIN`/`MAX`, `LIKE 'abc%'` y `UNIQUE`. Es el **índice por defecto**.

### 8.3 Hash: un salto directo al bucket

```mermaid
flowchart LR
    V["token = 'ab12…'"]
    F["hash('ab12…')<br/>= 0x9F3A51C2"]
    M["metapágina<br/>máscara → bucket 2"]
    subgraph BK["buckets (una página cada uno)"]
        direction TB
        B0["0: (hash, TID) …"]
        B1["1: lleno"]
        B2["<b>2: (0x9F3A51C2, (3,7))</b>"]
        B3["3: vacío"]
    end
    OV["página overflow"]
    HP["heap: ¿token == 'ab12…'?<br/>(descarta colisiones)"]

    V --> F --> M --> B2 --> HP
    B1 -.-> OV

    style B2 fill:#ef6c00,stroke:#e65100,color:#fff,stroke-width:2px
    style BK fill:#fff3e0,stroke:#ef6c00,stroke-width:2px
    style HP fill:#c8e6c9,stroke:#2e7d32,color:#000
```

- Guarda **solo el hash de 32 bits**, no la clave: ocupa lo mismo con claves largas o cortas.
- Crece **un bucket a la vez** (hashing lineal), no rehace toda la tabla.
- Solo responde `=`: no sirve para rangos, orden, `LIKE` ni `UNIQUE`.

> La `HashTable` del proyecto tiene interfaz de mapa pero **es un AVL**: se comporta como un B-tree (O(log n), ordenada), no como este índice (O(1), sin orden).

### 8.4 GiST: un molde de árbol, como `BinaryTreeBase` + Traits

Cada nodo interno guarda un **resumen** de su subárbol (la caja que encierra sus puntos, o el rango que cubre sus intervalos). La búsqueda baja solo por los hijos cuyo resumen toca la consulta, y como las cajas de hermanos **pueden solaparse**, a veces baja por varias ramas.

```mermaid
flowchart TB
    Q["consulta Q:<br/>puntos en la zona (100..120, 100..120)"]
    R["<b>raíz</b><br/>caja de todo el plano"]
    C1["caja R1<br/>(oeste)"]
    C2["caja R2<br/>(este)"]
    C3["caja R3<br/>(norte)"]
    P1["• • • •"]
    P2["• • • •"]
    P3["• • • •"]

    Q -.-> R
    R -->|"consistent: toca Q"| C1
    R -->|"consistent: toca Q"| C2
    R -.->|"no toca Q: se salta"| C3
    C1 --> P1
    C2 --> P2
    C3 --> P3

    classDef hit fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:2px
    classDef skip fill:#eeeeee,stroke:#9e9e9e,color:#000
    class R,C1,C2,P1,P2 hit
    class C3,P3 skip
```

El molde pone el árbol (`páginas · balanceo · WAL`); cada tipo de dato pone 5 funciones (`consistent`, `union`, `penalty`, `picksplit`, `distance`). Es la misma idea que `MerkleTree` con su `Hasher` (`leaf` / `combine`) o `BinaryTreeBase` con sus `Traits`.

Sirve para solapamiento (`&&`), contención (`@>`, `<@`), cercanía (`ORDER BY col <-> punto`) y restricciones `EXCLUDE` (por ejemplo, reservas que no pueden solaparse en la misma aula).

### 8.5 Cuál usar

```mermaid
flowchart TD
    Q{"¿Qué pregunta hace la consulta?"}
    E{"¿solapamiento, contención,<br/>cercanía o EXCLUDE?"}
    R{"¿rangos, orden, LIKE 'x%',<br/>UNIQUE o varias columnas?"}
    L{"¿clave larga y el tamaño<br/>del índice importa?"}
    GIST["<b>GiST</b>"]
    BT["<b>B-tree</b>"]
    HASH["<b>Hash</b>"]

    Q --> E
    E -->|"sí"| GIST
    E -->|"no"| R
    R -->|"sí"| BT
    R -->|"no: solo ="| L
    L -->|"sí"| HASH
    L -->|"no"| BT

    style GIST fill:#6a1b9a,stroke:#4a148c,color:#fff,stroke-width:3px
    style BT fill:#2e7d32,stroke:#1b5e20,color:#fff,stroke-width:3px
    style HASH fill:#ef6c00,stroke:#e65100,color:#fff,stroke-width:3px
```

| | B-tree | Hash | GiST |
|---|---|---|---|
| Estructura | árbol de páginas, hojas ordenadas y enlazadas | buckets + overflow + metapágina | árbol de resúmenes que pueden solaparse |
| Búsqueda | O(log n), con cientos de claves por nodo | O(1) promedio | O(log n) típico, puede bajar por varias ramas |
| Operadores | `= < > BETWEEN IN LIKE 'x%' ORDER BY` | `=` | `&& @> <@ <-> @@` según el tipo |
| `UNIQUE` | ✔ | ✘ | ✘ (pero `EXCLUDE` ✔) |
| Pariente en el proyecto | `AVLTree` | — (la `HashTable` es un AVL) | `BinaryTreeBase` + Traits, como `MerkleTree` + Hasher |
| Ejemplo | `indices/btree.sql` | `indices/hash.sql` | `indices/gist.sql` |
