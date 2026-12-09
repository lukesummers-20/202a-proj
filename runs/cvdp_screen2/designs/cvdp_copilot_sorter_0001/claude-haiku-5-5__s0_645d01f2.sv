module sorting_engine #(
    parameter N     = 8,                  // number of elements (>= 2)
    parameter WIDTH = 8                   // bits per element (>= 1)
) (
    input  logic               clk,       // clock
    input  logic               rst,       // asynchronous reset, active high
    input  logic               start,     // start request
    input  logic [N*WIDTH-1:0] in_data,   // unsorted array, element i at [i*WIDTH +: WIDTH]
    output logic               done,      // one-cycle pulse when out_data is updated
    output logic [N*WIDTH-1:0] out_data   // sorted array, element i at [i*WIDTH +: WIDTH]
);

    typedef enum logic [1:0] {
        S_IDLE = 2'd0,
        S_RUN  = 2'd1,
        S_FIN  = 2'd2,
        S_DONE = 2'd3
    } state_t;

    localparam int TOTAL = N * (N - 1);

    state_t                         state;
    logic [N*WIDTH-1:0]             arr;
    logic [N*WIDTH-1:0]             arr_nxt;
    logic [$clog2(TOTAL+1)-1:0]     cnt;
    logic [$clog2(N)-1:0]           pos;

    // Compare-and-swap of adjacent elements pos and pos+1
    always_comb begin
        logic [WIDTH-1:0] a;
        logic [WIDTH-1:0] b;
        arr_nxt = arr;
        a = arr[pos*WIDTH +: WIDTH];
        b = arr[(pos+1)*WIDTH +: WIDTH];
        if (a > b) begin
            arr_nxt[pos*WIDTH +: WIDTH]     = b;
            arr_nxt[(pos+1)*WIDTH +: WIDTH] = a;
        end
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= S_IDLE;
            done  <= 1'b0;
            cnt   <= '0;
            pos   <= '0;
        end else begin
            case (state)
                S_IDLE, S_DONE: begin
                    done <= 1'b0;
                    if (start) begin
                        arr   <= in_data;
                        cnt   <= '0;
                        pos   <= '0;
                        state <= S_RUN;
                    end else begin
                        state <= S_IDLE;
                    end
                end

                S_RUN: begin
                    arr <= arr_nxt;
                    if (pos == N - 2)
                        pos <= '0;
                    else
                        pos <= pos + 1'b1;
                    if (cnt == TOTAL - 1)
                        state <= S_FIN;
                    else
                        cnt <= cnt + 1'b1;
                end

                S_FIN: begin
                    done     <= 1'b1;
                    out_data <= arr;
                    state    <= S_DONE;
                end

                default: begin
                    state <= S_IDLE;
                    done  <= 1'b0;
                end
            endcase
        end
    end

endmodule
