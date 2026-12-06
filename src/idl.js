import { IDL } from '@icp-sdk/core/candid';
export const idlFactory = () => {
  const Link = IDL.Record({ title: IDL.Text, url: IDL.Text });
  const Card = IDL.Record({ id: IDL.Text, title: IDL.Text, description: IDL.Text, state: IDL.Text, owner: IDL.Text, blocked: IDL.Bool, evidence: IDL.Vec(Link) });
  const Input = IDL.Record({ projectId: IDL.Text, title: IDL.Text, lead: IDL.Text, columns: IDL.Vec(IDL.Text), cards: IDL.Vec(Card), sourceRevision: IDL.Text, sourceUpdatedAt: IDL.Int });
  const Snapshot = IDL.Record({ data: Input, revision: IDL.Nat, publishedAt: IDL.Int, publishedBy: IDL.Principal });
  const CompletionEntry = IDL.Record({ cardId: IDL.Text, completedAt: IDL.Int });
  const CardArchive = IDL.Record({ projectId: IDL.Text, cardId: IDL.Text, card: Card, completedAt: IDL.Int, sourceRevision: IDL.Text, archivedAt: IDL.Int, archivedBy: IDL.Principal, manual: IDL.Bool, active: IDL.Bool, restored: IDL.Bool });
  const Definition = IDL.Record({ term: IDL.Text, definition: IDL.Text, cardId: IDL.Opt(IDL.Text) });
  const PresentationInput = IDL.Record({ summary: IDL.Text, glossary: IDL.Vec(Definition), sourceRevision: IDL.Text });
  const Presentation = IDL.Record({ projectId: IDL.Text, data: PresentationInput, publishedAt: IDL.Int, publishedBy: IDL.Principal });
  const PlainSummaryInput = IDL.Record({ summary: IDL.Text, sourceRevision: IDL.Text });
  const PlainSummary = IDL.Record({ projectId: IDL.Text, data: PlainSummaryInput, publishedAt: IDL.Int, publishedBy: IDL.Principal });
  const ProjectInfoInput = IDL.Record({ repository: IDL.Text });
  const ProjectInfo = IDL.Record({ projectId: IDL.Text, data: ProjectInfoInput, publishedAt: IDL.Int, publishedBy: IDL.Principal });
  const PriorityItem = IDL.Record({ id: IDL.Text, title: IDL.Text, status: IDL.Text, blockedReason: IDL.Text, nextAction: IDL.Text, cardIds: IDL.Vec(IDL.Text) });
  const PriorityInput = IDL.Record({ items: IDL.Vec(PriorityItem), sourceRevision: IDL.Text });
  const PriorityList = IDL.Record({ projectId: IDL.Text, data: PriorityInput, publishedAt: IDL.Int, publishedBy: IDL.Principal });
  const ProductInput = IDL.Record({ title: IDL.Text, cto: IDL.Text, summary: IDL.Text, projectIds: IDL.Vec(IDL.Text) });
  const ProductPriorityItem = IDL.Record({ projectId: IDL.Text, status: IDL.Text, blockedReason: IDL.Text, nextAction: IDL.Text });
  const Product = IDL.Record({ id: IDL.Text, data: ProductInput, items: IDL.Vec(ProductPriorityItem), revision: IDL.Nat, updatedAt: IDL.Int, updatedBy: IDL.Principal });
  const CycleRule = IDL.Record({ enabled: IDL.Bool, threshold: IDL.Nat, amount: IDL.Nat });
  const Observation = IDL.Record({ balance: IDL.Nat, dailyIdleBurn: IDL.Nat, at: IDL.Int });
  const Topup = IDL.Record({ target: IDL.Principal, amount: IDL.Nat, at: IDL.Int, block: IDL.Opt(IDL.Nat), state: IDL.Text });
  const CycleTarget = IDL.Record({ id: IDL.Principal, rule: IDL.Opt(CycleRule), observation: IDL.Opt(Observation), lastTopup: IDL.Opt(Topup) });
  const Conversion = IDL.Record({ amount: IDL.Nat, timestamp: IDL.Nat64, payment: IDL.Opt(IDL.Nat64), minted: IDL.Opt(IDL.Nat) });
  const TreasuryOverview = IDL.Record({
    account: IDL.Principal, canSpend: IDL.Bool, targets: IDL.Vec(CycleTarget),
    conversion: IDL.Opt(Conversion), history: IDL.Vec(Topup), conversionStatus: IDL.Text,
  });
  const TreasuryBalances = IDL.Record({ icp: IDL.Opt(IDL.Nat), tcycles: IDL.Opt(IDL.Nat), icpFee: IDL.Opt(IDL.Nat), withdrawalFee: IDL.Opt(IDL.Nat) });
  return IDL.Service({
    treasuryOverview: IDL.Func([], [TreasuryOverview], ['query']),
    treasuryBalances: IDL.Func([], [TreasuryBalances], []),
    refreshCycleBalances: IDL.Func([], [], []),
    saveCycleRule: IDL.Func([IDL.Principal, CycleRule], [], []),
    convertTreasuryIcp: IDL.Func([IDL.Opt(IDL.Nat)], [], []),
    listProducts: IDL.Func([], [IDL.Vec(Product)], ['query']),
    canManageProduct: IDL.Func([IDL.Text], [IDL.Bool], ['query']),
    upsertProduct: IDL.Func([IDL.Text, ProductInput, IDL.Nat], [IDL.Nat], []),
    publishProductPriorities: IDL.Func([IDL.Text, IDL.Vec(ProductPriorityItem), IDL.Nat], [IDL.Nat], []),
    publishProductOverview: IDL.Func([IDL.Text, IDL.Text, IDL.Nat], [IDL.Nat], []),
    setProductManager: IDL.Func([IDL.Text, IDL.Principal, IDL.Bool], [], []),
    canManageProject: IDL.Func([IDL.Text], [IDL.Bool], ['query']),
    transferTaskId: IDL.Func([IDL.Text, IDL.Text, IDL.Text, IDL.Text, IDL.Text], [], []),
    listTaskIds: IDL.Func([IDL.Text, IDL.Nat, IDL.Nat], [IDL.Vec(IDL.Record({cardId: IDL.Text, taskId: IDL.Text}))], ['query']),
    publishWithPriorities: IDL.Func([Input, IDL.Nat, PriorityInput], [IDL.Nat], []),
    listArchives: IDL.Func([IDL.Text, IDL.Nat, IDL.Nat], [IDL.Vec(CardArchive)], ['query']),
    listArchiveHistory: IDL.Func([IDL.Text, IDL.Nat, IDL.Nat], [IDL.Vec(CardArchive)], ['query']),
    listCompletionMetadata: IDL.Func([IDL.Text, IDL.Nat, IDL.Nat], [IDL.Vec(CardArchive)], ['query']),
    publishCompletionMetadata: IDL.Func([IDL.Text, IDL.Text, IDL.Vec(CompletionEntry)], [], []),
    archiveCard: IDL.Func([IDL.Text, IDL.Text, IDL.Text], [], []),
    restoreCard: IDL.Func([IDL.Text, IDL.Text, IDL.Int, IDL.Text], [Card], []),
    listPresentations: IDL.Func([], [IDL.Vec(Presentation)], ['query']),
    publishPresentation: IDL.Func([IDL.Text, PresentationInput], [], []),
    listPlainSummaries: IDL.Func([], [IDL.Vec(PlainSummary)], ['query']),
    publishPlainSummary: IDL.Func([IDL.Text, PlainSummaryInput], [], []),
    listProjectInfo: IDL.Func([], [IDL.Vec(ProjectInfo)], ['query']),
    publishProjectInfo: IDL.Func([IDL.Text, ProjectInfoInput], [], []),
    listPriorities: IDL.Func([], [IDL.Vec(PriorityList)], ['query']),
    publishPriorities: IDL.Func([IDL.Text, PriorityInput], [], []),
    session: IDL.Func([], [IDL.Record({ principal: IDL.Principal, canRead: IDL.Bool, isAdmin: IDL.Bool })], ['query']),
    listBoards: IDL.Func([], [IDL.Vec(Snapshot)], ['query']),
    redeemInvite: IDL.Func([IDL.Text], [], []),
    cycleBalance: IDL.Func([], [IDL.Nat], ['query']),
    publish: IDL.Func([Input, IDL.Nat], [IDL.Nat], []),
    setInvite: IDL.Func([IDL.Text], [], []),
    setAdmin: IDL.Func([IDL.Principal, IDL.Bool], [], []),
    setViewer: IDL.Func([IDL.Principal, IDL.Bool], [], []),
    setPublisher: IDL.Func([IDL.Text, IDL.Principal, IDL.Bool], [], []),
  });
};
