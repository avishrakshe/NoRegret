export const NoRegretLensAbi = [
  {
    "type": "function",
    "name": "curators",
    "inputs": [
      {
        "name": "hook",
        "type": "address",
        "internalType": "contract NoRegretHook"
      }
    ],
    "outputs": [
      {
        "name": "out",
        "type": "tuple[]",
        "internalType": "struct NoRegretLens.CuratorView[]",
        "components": [
          {
            "name": "id",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "c",
            "type": "tuple",
            "internalType": "struct INoRegretHook.Curator",
            "components": [
              {
                "name": "owner",
                "type": "address",
                "internalType": "address"
              },
              {
                "name": "feeVote",
                "type": "uint24",
                "internalType": "uint24"
              },
              {
                "name": "tickLower",
                "type": "int24",
                "internalType": "int24"
              },
              {
                "name": "tickUpper",
                "type": "int24",
                "internalType": "int24"
              },
              {
                "name": "active",
                "type": "bool",
                "internalType": "bool"
              },
              {
                "name": "retiring",
                "type": "bool",
                "internalType": "bool"
              },
              {
                "name": "nextTickLower",
                "type": "int24",
                "internalType": "int24"
              },
              {
                "name": "nextTickUpper",
                "type": "int24",
                "internalType": "int24"
              },
              {
                "name": "lastProposal",
                "type": "uint40",
                "internalType": "uint40"
              },
              {
                "name": "liquidity",
                "type": "uint128",
                "internalType": "uint128"
              },
              {
                "name": "bondShares",
                "type": "uint128",
                "internalType": "uint128"
              },
              {
                "name": "weight",
                "type": "uint256",
                "internalType": "uint256"
              },
              {
                "name": "alloc",
                "type": "uint256",
                "internalType": "uint256"
              },
              {
                "name": "start0",
                "type": "uint256",
                "internalType": "uint256"
              },
              {
                "name": "start1",
                "type": "uint256",
                "internalType": "uint256"
              },
              {
                "name": "fees0",
                "type": "uint256",
                "internalType": "uint256"
              },
              {
                "name": "fees1",
                "type": "uint256",
                "internalType": "uint256"
              },
              {
                "name": "excessIndex",
                "type": "uint256",
                "internalType": "uint256"
              },
              {
                "name": "highWaterMark",
                "type": "uint256",
                "internalType": "uint256"
              },
              {
                "name": "lastScore",
                "type": "int256",
                "internalType": "int256"
              }
            ]
          },
          {
            "name": "value",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "fees0",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "fees1",
            "type": "uint256",
            "internalType": "uint256"
          }
        ]
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "previewDeposit",
    "inputs": [
      {
        "name": "hook",
        "type": "address",
        "internalType": "contract NoRegretHook"
      },
      {
        "name": "amount0",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "amount1",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "previewWithdraw",
    "inputs": [
      {
        "name": "hook",
        "type": "address",
        "internalType": "contract NoRegretHook"
      },
      {
        "name": "shares",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "a0",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "a1",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "spot",
    "inputs": [
      {
        "name": "hook",
        "type": "address",
        "internalType": "contract NoRegretHook"
      }
    ],
    "outputs": [
      {
        "name": "sqrtPriceX96",
        "type": "uint160",
        "internalType": "uint160"
      },
      {
        "name": "tick",
        "type": "int24",
        "internalType": "int24"
      },
      {
        "name": "liquidity",
        "type": "uint128",
        "internalType": "uint128"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "uncollectedFees",
    "inputs": [
      {
        "name": "hook",
        "type": "address",
        "internalType": "contract NoRegretHook"
      },
      {
        "name": "id",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "f0",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "f1",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  }
] as const;
