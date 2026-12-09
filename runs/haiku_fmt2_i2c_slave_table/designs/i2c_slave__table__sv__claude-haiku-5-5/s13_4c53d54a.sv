module i2c_sync_filter (
    input  logic clk,
    input  logic rst,
    input  logic in,
    output logic out
);
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            out <= 1'b1;
            cnt <= 3'd0;
        end else if (in == out) begin
            cnt <= 3'd0;
        end else if (cnt == 3'd4) begin
            out <= in;
            cnt <= 3'd0;
        end else begin
            cnt <= cnt + 3'd1;
        end
    end
endmodule

module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);
    typedef enum logic [2:0] {
        ST_IDLE,
        ST_ADDR,
        ST_WPTR,
        ST_WDATA,
        ST_RD
    } state_t;

    state_t      state;
    logic        scl_f, sda_f;
    logic        scl_p, sda_p;
    logic [3:0]  bcnt;
    logic [7:0]  shreg;
    logic [7:0]  ptr;
    logic [7:0]  rd_val;
    logic        start_ev, stop_ev, scl_rise, scl_fall;
    logic        addr_match;

    i2c_sync_filter u_scl_filt (.clk(clk), .rst(rst), .in(scl),   .out(scl_f));
    i2c_sync_filter u_sda_filt (.clk(clk), .rst(rst), .in(sda_i), .out(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    assign start_ev  = sda_p & ~sda_f & scl_f;
    assign stop_ev   = ~sda_p & sda_f & scl_f;
    assign scl_rise  = ~scl_p & scl_f;
    assign scl_fall  = scl_p & ~scl_f;
    assign addr_match = (shreg[7:1] == 7'h3C);

    // Read-side multiplexer based on the current pointer
    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= ST_IDLE;
            bcnt  <= 4'd0;
            shreg <= 8'd0;
            ptr   <= 8'd0;
            sda_o <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
            state <= ST_ADDR;
            bcnt  <= 4'd0;
        end else if (stop_ev) begin
            state <= ST_IDLE;
            bcnt  <= 4'd0;
        end else if (scl_rise) begin
            case (state)
                ST_ADDR, ST_WPTR, ST_WDATA: begin
                    if (bcnt < 4'd8) begin
                        shreg <= {shreg[6:0], sda_f};
                        bcnt  <= bcnt + 4'd1;
                    end else begin
                        // ninth rising edge: byte complete, acknowledge bit sampled
                        bcnt <= 4'd0;
                        case (state)
                            ST_ADDR: begin
                                if (addr_match) begin
                                    if (shreg[0]) begin
                                        state <= ST_RD;
                                        shreg <= rd_val;
                                        ptr   <= ptr + 8'd1;
                                    end else begin
                                        state <= ST_WPTR;
                                    end
                                end else begin
                                    state <= ST_IDLE;
                                end
                            end
                            ST_WPTR: begin
                                ptr   <= shreg;
                                state <= ST_WDATA;
                            end
                            default: begin // ST_WDATA
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        endcase
                    end
                end
                ST_RD: begin
                    if (bcnt < 4'd8) begin
                        shreg <= {shreg[6:0], 1'b0};
                        bcnt  <= bcnt + 4'd1;
                    end else begin
                        bcnt <= 4'd0;
                        if (sda_f == 1'b0) begin
                            // master acknowledged: send next byte
                            shreg <= rd_val;
                            ptr   <= ptr + 8'd1;
                        end else begin
                            // master did not acknowledge: stop sending
                            state <= ST_IDLE;
                        end
                    end
                end
                default: ;
            endcase
        end else if (scl_fall) begin
            case (state)
                ST_ADDR: begin
                    if (bcnt == 4'd8)
                        sda_o <= ~addr_match;   // ack only our address
                    else
                        sda_o <= 1'b1;
                end
                ST_WPTR, ST_WDATA: begin
                    if (bcnt == 4'd8)
                        sda_o <= 1'b0;          // acknowledge write bytes
                    else
                        sda_o <= 1'b1;
                end
                ST_RD: begin
                    if (bcnt < 4'd8)
                        sda_o <= shreg[7];
                    else
                        sda_o <= 1'b1;          // release for master ack/nack
                end
                default: sda_o <= 1'b1;
            endcase
        end
    end

endmodule
