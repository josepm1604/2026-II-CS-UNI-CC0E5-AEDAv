# AVL y HashTable

## La idea

```mermaid
flowchart LR
    BT["<b>ÁRBOL BINARIO</b><br/><br/>menores a la izquierda,<br/>mayores a la derecha"]
    AVL["<b>ÁRBOL AVL</b><br/><br/>un árbol binario<br/>que se equilibra solo"]
    HT["<b>TABLA HASH</b><br/><br/>una agenda: nombre → dato<br/>por dentro es un AVL"]

    BT ==>|"le agrega equilibrio"| AVL
    AVL ==>|"se usa dentro de"| HT

    classDef bt fill:#2e7d32,stroke:#1b5e20,color:#ffffff,stroke-width:3px
    classDef avl fill:#1565c0,stroke:#0d47a1,color:#ffffff,stroke-width:3px
    classDef ht fill:#ef6c00,stroke:#e65100,color:#ffffff,stroke-width:3px
    class BT bt
    class AVL avl
    class HT ht
```

```mermaid
flowchart LR
    subgraph SIN["BST: llegan 1, 2, 3, 4, 5, 6, 7"]
        direction TB
        a1((1)) --> a2((2)) --> a3((3)) --> a4((4)) --> a5((5)) --> a6((6)) --> a7((7))
    end

    subgraph CON["AVL: llegan 1, 2, 3, 4, 5, 6, 7"]
        direction TB
        b4((4))
        b2((2))
        b6((6))
        b1((1))
        b3((3))
        b5((5))
        b7((7))
        b4 --> b6
        b4 --> b2
        b2 --> b1
        b2 --> b3
        b6 --> b5
        b6 --> b7
    end

    SIN ~~~ CON

    classDef malo fill:#ffcdd2,stroke:#c62828,color:#b71c1c,stroke-width:2px
    classDef bueno fill:#c8e6c9,stroke:#2e7d32,color:#1b5e20,stroke-width:2px
    class a1,a2,a3,a4,a5,a6,a7 malo
    class b1,b2,b3,b4,b5,b6,b7 bueno
    style SIN fill:#fff5f5,stroke:#c62828
    style CON fill:#f1f8e9,stroke:#2e7d32
```

```mermaid
flowchart LR
    K["&quot;ana&quot;"]
    A["AVL ordenado<br/>por clave (#lt;)"]
    V["{ ana : 21 }"]

    K --> A --> V

    classDef persona fill:#fff3e0,stroke:#ef6c00,color:#e65100,stroke-width:2px
    classDef arbol fill:#1565c0,stroke:#0d47a1,color:#ffffff,stroke-width:2px
    classDef dato fill:#ef6c00,stroke:#e65100,color:#ffffff,stroke-width:2px
    class K persona
    class A arbol
    class V dato
```

## Herencia: BinaryTree → AVLTree → HashTable

```mermaid
flowchart TB
    OPS["<b>SearchTraversalOps</b><br/>mutex · call · FirstThat · #lt;#lt; · #gt;#gt; · print_tree"]

    BT["<b>BinaryTree#lt;Traits, Ops#gt;</b><br/><br/>insert · insert_unique · remove<br/>find · contains · height · swap<br/>6 recorridos<br/><br/><i>hooks virtuales:</i><br/>after_insert · after_remove<br/>replacement · height · print_node"]

    AVL["<b>AVLTree#lt;Traits, Ops#gt;</b><br/><br/><i>solo sobrescribe los hooks</i><br/>+ rotate con balances<br/>+ redistribute"]

    HT["<b>HashTable#lt;Key, Value#gt;</b><br/><br/>operator[]<br/>find(key) · contains(key) · remove(key)"]

    HE["<b>MapEntry#lt;Key, Value#gt;</b><br/>m_key · m_value<br/>operator#lt; por key"]

    OPS -->|"hereda"| BT
    BT -->|"hereda"| AVL
    AVL -->|"hereda<br/>AVLTraits#lt;MapEntry#gt;"| HT
    HT -.->|"valor de cada nodo"| HE

    classDef ops fill:#455a64,stroke:#263238,color:#fff,stroke-width:2px
    classDef bt fill:#2e7d32,stroke:#1b5e20,color:#fff,stroke-width:3px
    classDef avl fill:#1565c0,stroke:#0d47a1,color:#fff,stroke-width:3px
    classDef ht fill:#ef6c00,stroke:#e65100,color:#fff,stroke-width:3px
    classDef he fill:#ffe0b2,stroke:#ef6c00,color:#000,stroke-width:2px
    class OPS ops
    class BT bt
    class AVL avl
    class HT ht
    class HE he
```

```mermaid
classDiagram
    direction TB
    class BinaryTree~Traits, Ops~ {
        -NodePtr m_root
        -size_t m_size
        -Compare m_comp
        +insert(value, ref)
        +insert_unique(value, ref) pair
        +remove(value) bool
        +find(value) value_type*
        +contains(value) bool
        +height() size_t
        +tree_view() View
        #after_insert(node)*
        #after_remove(parent, side)*
        #replacement(node)* NodePtr
        #height(node)* size_t
        #print_node(os, node)*
        #rotate(x, dir) NodePtr
    }
    class AVLTree~Traits, Ops~ {
        #after_insert(node)
        #after_remove(parent, side)
        #replacement(node) NodePtr
        #height(node) size_t
        #print_node(os, node)
        -rotate(x, dir) NodePtr
        -redistribute(x) NodePtr
    }
    class HashTable~Key, Value~ {
        +operator[](key) Value&
        +find(key) Value*
        +contains(key) bool
        +remove(key) bool
    }
    class MapEntry~Key, Value~ {
        -Key m_key
        -Value m_value
        +operator<()
    }
    BinaryTree <|-- AVLTree
    AVLTree <|-- HashTable
    HashTable *-- MapEntry
```

## Nodos y traits

```mermaid
flowchart LR
    GN["<b>GeneralNode#lt;T#gt;</b><br/>m_value · m_ref"]
    BTN["<b>BinaryTreeNode#lt;T, Derived#gt;</b><br/>m_pChild[2] · m_pParent"]
    AVN["<b>AVLNode#lt;T#gt;</b><br/>m_balance"]

    BTT["<b>BinaryTreeTraits#lt;T, Cmp, Node#gt;</b><br/>Node = BinaryTreeNode#lt;T#gt;"]
    AVT["<b>AVLTraits#lt;T, Cmp#gt;</b><br/>Node = AVLNode#lt;T#gt;"]

    GN --> BTN -->|"CRTP: Derived = AVLNode#lt;T#gt;"| AVN
    BTT -.->|"usa"| BTN
    AVT -.->|"usa"| AVN
    AVT -->|"alias de"| BTT

    classDef base fill:#fff59d,stroke:#f9a825,color:#000,stroke-width:2px
    classDef bt fill:#a5d6a7,stroke:#2e7d32,color:#000,stroke-width:2px
    classDef avl fill:#90caf9,stroke:#1565c0,color:#000,stroke-width:2px
    classDef pack fill:#ce93d8,stroke:#8e24aa,color:#000,stroke-width:2px
    class GN base
    class BTN bt
    class AVN avl
    class BTT,AVT pack
```

```mermaid
flowchart LR
    subgraph NODO["AVLNode#lt;MapEntry#gt;"]
        direction TB
        subgraph HE["m_value: MapEntry"]
            direction LR
            k["m_key<br/>&quot;ana&quot;"]
            v["m_value<br/>21"]
        end
        r["m_ref = 0"]
        p["m_pChild[2] · m_pParent"]
        b["m_balance"]
    end

    style NODO fill:#e3f2fd,stroke:#1565c0,stroke-width:2px
    style HE fill:#fff3e0,stroke:#ef6c00,stroke-width:2px
    style k fill:#ffe0b2,stroke:#ef6c00,color:#000
    style v fill:#ffe0b2,stroke:#ef6c00,color:#000
```

## Iteradores

```mermaid
classDiagram
    direction LR
    class GeneralIterator~Derived, T~ {
        #pointer m_ptr
        +operator*()
        +operator->()
        +operator==()
    }
    class BinaryTreeIterator~Node, Order, Reverse~ {
        +operator++()
    }
    class TraversalPolicy~Order, Reverse~ {
        +first(root)$
        +next(cur)$
    }
    class TreeTraversal~Iterator~ {
        +begin()
        +end()
    }
    GeneralIterator <|-- BinaryTreeIterator
    BinaryTreeIterator ..> TraversalPolicy : usa
    TreeTraversal ..> BinaryTreeIterator : crea
```

```mermaid
flowchart LR
    subgraph POL["TraversalPolicy"]
        direction TB
        IN["InOrder"]
        PRE["PreOrder"]
        POST["PostOrder"]
    end

    subgraph REC["BinaryTree"]
        direction TB
        r1["InOrder()"]
        r2["ReverseInOrder()"]
        r3["PreOrder()"]
        r4["ReversePreOrder()"]
        r5["PostOrder()"]
        r6["ReversePostOrder()"]
    end

    IN -->|"Reverse = false"| r1
    IN -->|"Reverse = true"| r2
    PRE -->|"Reverse = false"| r3
    POST -->|"Reverse = true"| r4
    POST -->|"Reverse = false"| r5
    PRE -->|"Reverse = true"| r6

    style POL fill:#e3f2fd,stroke:#1e88e5,stroke-width:2px
    style REC fill:#e8f5e9,stroke:#2e7d32,stroke-width:2px
```

## Visualización

```mermaid
flowchart LR
    subgraph CONT["Contenedores"]
        direction TB
        BTV["BinaryTree::View<br/>Handle = const Node*"]
        HPV["Heap::View<br/>Handle = size_t"]
        LIN["Vector · listas<br/>begin() / end()"]
    end

    TV{{"concept TreeView<br/>root · child · valid · label"}}
    LV{{"concept LinearView"}}

    VO["VisualOp<br/>print_tree(os, layout)<br/>print_linear · visualize"]

    PT["visual::print_tree"]
    L1["Layout::Vertical"]
    L2["Layout::Sideways"]
    L3["Layout::Cursor"]
    PL["visual::print_linear<br/>chain · cells"]

    BTV --> TV
    HPV --> TV
    LIN --> LV
    VO --> PT
    VO --> PL
    TV --> PT
    LV --> PL
    PT --> L1
    PT --> L2
    PT --> L3

    style CONT fill:#e8f5e9,stroke:#2e7d32,stroke-width:2px
    classDef concept fill:#f3e5f5,stroke:#8e24aa,color:#000,stroke-width:2px
    classDef op fill:#455a64,stroke:#263238,color:#fff,stroke-width:2px
    classDef algo fill:#fce4ec,stroke:#d81b60,color:#000,stroke-width:2px
    class TV,LV concept
    class VO op
    class PT,L1,L2,L3,PL algo
```

## `tabla["ana"] = 21`

```mermaid
sequenceDiagram
    autonumber
    actor U as Usuario
    participant HT as HashTable
    participant BT as BinaryTree
    participant AVL as AVLTree

    U->>HT: tabla["ana"] = 21
    HT->>BT: insert_unique(Entry("ana"), Ref{})
    Note over BT: bloquea el mutex
    BT->>BT: baja comparando claves con #lt;
    alt ya existe
        BT-->>HT: entrada existente
    else nueva
        BT->>AVL: after_insert(nodo)
        AVL->>AVL: actualiza balances y rota si ±2
        BT-->>HT: entrada nueva
    end
    HT-->>U: Value&
    U->>U: = 21
```
