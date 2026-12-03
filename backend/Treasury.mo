module {
  public type Account = { owner : Principal; subaccount : ?Blob };
  public type Rule = { enabled : Bool; threshold : Nat; amount : Nat };
  public type Observation = { balance : Nat; dailyIdleBurn : Nat; at : Int };
  public type Topup = { target : Principal; amount : Nat; at : Int; block : ?Nat; state : Text };
  public type Conversion = { amount : Nat; timestamp : Nat64; payment : ?Nat64; minted : ?Nat };
  public type Status = {
    cycles : Nat;
    idle_cycles_burned_per_day : Nat;
  };
  public type Target = {
    id : Principal;
    rule : ?Rule;
    observation : ?Observation;
    lastTopup : ?Topup;
  };
  public type Overview = {
    account : Principal;
    canSpend : Bool;
    targets : [Target];
    conversion : ?Conversion;
    history : [Topup];
    conversionStatus : Text;
  };
  public type Balances = { icp : ?Nat; tcycles : ?Nat; icpFee : ?Nat; withdrawalFee : ?Nat };
  public type RejectCode = {
    #NoError; #CanisterError; #SysTransient; #DestinationInvalid;
    #Unknown; #SysFatal; #CanisterReject
  };
  public type WithdrawError = {
    #GenericError : { message : Text; error_code : Nat };
    #TemporarilyUnavailable;
    #FailedToWithdraw : { fee_block : ?Nat; rejection_code : RejectCode; rejection_reason : Text };
    #Duplicate : { duplicate_of : Nat };
    #BadFee : { expected_fee : Nat };
    #InvalidReceiver : { receiver : Principal };
    #CreatedInFuture : { ledger_time : Nat64 };
    #TooOld;
    #InsufficientFunds : { balance : Nat };
  };
  public type TransferError = {
    #BadFee : { expected_fee : Nat };
    #BadBurn : { min_burn_amount : Nat };
    #InsufficientFunds : { balance : Nat };
    #TooOld;
    #CreatedInFuture : { ledger_time : Nat64 };
    #TemporarilyUnavailable;
    #Duplicate : { duplicate_of : Nat };
    #GenericError : { error_code : Nat; message : Text };
  };
  public type NotifyError = {
    #Refunded : { reason : Text; block_index : ?Nat64 };
    #Processing;
    #TransactionTooOld : Nat64;
    #InvalidTransaction : Text;
    #Other : { error_code : Nat64; error_message : Text };
  };

  public let management : actor {
    canister_status : shared { canister_id : Principal } -> async Status;
  } = actor "aaaaa-aa";
  public let cycles : actor {
    icrc1_balance_of : shared query Account -> async Nat;
    icrc1_fee : shared query () -> async Nat;
    withdraw : shared { amount : Nat; from_subaccount : ?Blob; to : Principal; created_at_time : ?Nat64 }
      -> async { #Ok : Nat; #Err : WithdrawError };
  } = actor "um5iw-rqaaa-aaaaq-qaaba-cai";
  public let icp : actor {
    icrc1_fee : shared query () -> async Nat;
    icrc1_balance_of : shared query Account -> async Nat;
    icrc1_transfer : shared {
      from_subaccount : ?Blob; to : Account; amount : Nat; fee : ?Nat;
      memo : ?Blob; created_at_time : ?Nat64;
    } -> async { #Ok : Nat; #Err : TransferError };
  } = actor "ryjl3-tyaaa-aaaaa-aaaba-cai";
  public let cmc : actor {
    notify_mint_cycles : shared { block_index : Nat64; to_subaccount : ?Blob; deposit_memo : ?Blob }
      -> async { #Ok : { block_index : Nat; minted : Nat; balance : Nat }; #Err : NotifyError };
  } = actor "rkp4c-7iaaa-aaaaa-aaaca-cai";
}
