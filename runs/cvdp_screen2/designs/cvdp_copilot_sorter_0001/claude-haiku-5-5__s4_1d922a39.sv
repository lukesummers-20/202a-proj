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

    // Total number of compare-and-swap steps: N passes of N-1 comparisons each
    localparam int T = N * (N - 1);

    typedef enum logic [1:0] {IDLE, RUN, FIN} state_t;
    state_t state;

    logic [N*WIDTH-1:0]          arr;     // working array
    logic [N*WIDTH-1:0]          nxt;     // array after one compare-and-swap
    logic [$clog2(N)-1:0]        j;       // comparison position (pair j, j+1)
    logic [$clog2(T+2)-1:0]      cnt;     // number of swap steps performed
    logic [WIDTH-1:0]            ea, eb;

    // Combinational compare-and-swap of pair (j, j+1)
    always_comb begin
        nxt = arr;
        ea  = arr[j*WIDTH +: WIDTH];
        eb  = arr[(j+1)*WIDTH +: WIDTH];
        if (ea > eb) begin
            nxt[j*WIDTH +: WIDTH]     = eb;
            nxt[(j+1)*WIDTH +: WIDTH] = ea;
        end
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state    <= IDLE;
            done     <= 1'b0;
            cnt      <= '0;
            j        <= '0;
            arr      <= '0;
        end
        else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        arr   <= in_data;
                        cnt   <= '0;
                        j     <= '0;
                        state <= RUN;
                    end
                end

                RUN: begin
                    if (cnt < T) begin
                        arr <= nxt;
                        cnt <= cnt + 1'b1;
                        j   <= (j == N - 2) ? '0 : j + 1'b1;
                    end
                    else begin
                        done     <= 1'b1;
                        out_data <= arr;
                        state    <= FIN;
                    end
                end

                FIN: begin
                    done <= 1'b0;
                    if (start) begin
                        arr   <= in_data;
                        cnt   <= '0;
                        j     <= '0;
                        state <= RUN;
                    end
                    else begin
                        state <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
