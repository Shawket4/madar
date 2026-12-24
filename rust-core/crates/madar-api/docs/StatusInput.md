# StatusInput

## Properties

Name | Type | Description | Notes
------------ | ------------- | ------------- | -------------
**from** | Option<**String**> | The step the caller saw the order on. Needed to go BACK: without it, a step behind the order is a stale screen's tap, answered with the order as it stands and nothing written. With it, an order that has moved since is a 409. Additive. | [optional]
**status** | **String** | Target line step: \"confirmed\" | \"preparing\" | \"ready\" | \"out_for_delivery\". The landed step is stamped and all other step stamps are cleared, and at most one customer WhatsApp fires (the last newly-crossed step that has one). Sending the step the order is already on answers the order as it stands. | 

[[Back to Model list]](../README.md#documentation-for-models) [[Back to API list]](../README.md#documentation-for-api-endpoints) [[Back to README]](../README.md)


